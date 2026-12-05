import Foundation
import Testing
@testable import BinManCore

/// MCP over stdio, driven through real pipes the way the CLI drives `BinMan --mcp`.
@Suite struct MCPServerTests {
    let mac: FakeMac
    let server: MCPServer

    init() throws {
        mac = try FakeMac()
        server = MCPServer(tools: mac.tools(), version: "9.9.9")
    }

    /// Writes the lines to the server's stdin, closes it, and returns every line it printed.
    func converse(_ lines: [String]) throws -> [JSONValue] {
        var input: [Int32] = [-1, -1], output: [Int32] = [-1, -1]
        #expect(pipe(&input) == 0 && pipe(&output) == 0)
        let server = self.server
        let done = DispatchSemaphore(value: 0)
        Thread.detachNewThread {
            server.serve(input: input[0], output: output[1])
            close(output[1])
            done.signal()
        }
        // Written in awkward pieces: lines split across writes must still come out whole.
        let bytes = Data(lines.map { $0 + "\n" }.joined().utf8)
        var offset = 0
        while offset < bytes.count {
            let size = min(13, bytes.count - offset)
            MCPServer.writeAll(bytes.subdata(in: offset..<(offset + size)), to: input[1])
            offset += size
        }
        close(input[1])
        let out = ChildProcess.readAll(output[0])
        done.wait()
        close(input[0])
        let text = String(decoding: out, as: UTF8.self)
        #expect(text.hasSuffix("\n") || text.isEmpty)
        return try text.split(separator: "\n").map { try JSONValue.parse(String($0)) }
    }

    @Test func aFullSessionOverPipes() throws {
        try mac.file("Downloads/thing.zip", bytes: 8192)
        let replies = try converse([
            #"{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-06-18","capabilities":{},"clientInfo":{"name":"test","version":"1"}}}"#,
            #"{"jsonrpc":"2.0","method":"notifications/initialized"}"#,
            #"{"jsonrpc":"2.0","id":"two","method":"tools/list","params":{}}"#,
            #"{"jsonrpc":"2.0","id":3,"method":"tools/call","params":{"name":"list_folder","arguments":{"path":"~/Downloads"}}}"#,
            #"{"jsonrpc":"2.0","id":4,"method":"ping"}"#,
        ])
        // Four requests, four replies; the notification got none.
        #expect(replies.map { $0["id"] } == [1, "two", 3, 4])
        #expect(replies.allSatisfy { $0["jsonrpc"] == "2.0" })

        let initialize = try #require(replies[0]["result"])
        #expect(initialize["protocolVersion"] == "2025-06-18")
        #expect(initialize["capabilities"]?["tools"] != nil)
        #expect(initialize["serverInfo"]?["name"] == "binman")
        #expect(initialize["serverInfo"]?["version"] == "9.9.9")

        let tools = try #require(replies[1]["result"]?["tools"]?.array)
        #expect(tools.count == 10)
        for tool in tools {
            #expect(tool["name"]?.string != nil)
            #expect(tool["description"]?.string != nil)
            #expect(tool["inputSchema"]?["type"] == "object")
        }

        let call = try #require(replies[2]["result"])
        #expect(call["isError"] == false)
        let content = try #require(call["content"]?[0])
        #expect(content["type"] == "text")
        let payload = try JSONValue.parse(try #require(content["text"]?.string))
        #expect(payload["items"]?[0]?["name"] == "thing.zip")

        #expect(replies[3]["result"] == .object([:]))
    }

    @Test func errorsUseTheRightCodes() throws {
        let replies = try converse([
            "this is not json",
            #"{"jsonrpc":"2.0","id":10,"method":"resources/list"}"#,
            #"{"jsonrpc":"2.0","id":11,"method":"tools/call","params":{"name":"delete_everything","arguments":{}}}"#,
            #"{"jsonrpc":"2.0","id":12,"method":"tools/call","params":{"arguments":{}}}"#,
            #"{"jsonrpc":"2.0","id":13,"method":"tools/call","params":{"name":"measure","arguments":"~"}}"#,
            #"{"id":14,"method":"ping"}"#,
            #"{"jsonrpc":"2.0","id":{"nested":true},"method":"ping"}"#,
            #"{"jsonrpc":"2.0","method":"notifications/whatever"}"#,
            #"{"jsonrpc":"2.0","id":99,"result":{}}"#,
            "",
        ])
        func code(_ i: Int) -> Int64? { replies[i]["error"]?["code"]?.int }
        #expect(replies.count == 7)   // the notification, the stray response and the blank line get nothing
        #expect(code(0) == -32700 && replies[0]["id"] == .null)
        #expect(code(1) == -32601 && replies[1]["id"] == 10)
        #expect(code(2) == -32602)
        #expect(replies[2]["error"]?["message"]?.string?.contains("delete_everything") == true)
        #expect(code(3) == -32602)
        #expect(code(4) == -32602)
        #expect(code(5) == -32600 && replies[5]["id"] == 14)
        #expect(code(6) == -32600)
    }

    @Test func toolRefusalsAreResultsNotProtocolErrors() throws {
        try mac.file(".ssh/key")
        let replies = try converse([#"{"jsonrpc":"2.0","id":1,"method":"tools/call","params":{"name":"list_folder","arguments":{"path":"~/.ssh"}}}"#])
        let result = try #require(replies.first?["result"])
        #expect(result["isError"] == true)
        #expect(replies.first?["error"] == nil)
        #expect(result["content"]?[0]?["text"]?.string?.contains("Bin Man keeps out") == true)
    }

    @Test func olderProtocolVersionsAreEchoedAndUnknownOnesGetOurs() {
        func version(_ asked: String) -> JSONValue? {
            let line = #"{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"\#(asked)"}}"#
            return server.handle(line: Data(line.utf8)).flatMap { try? JSONValue.parse($0) }?["result"]?["protocolVersion"]
        }
        #expect(version("2024-11-05") == "2024-11-05")
        #expect(version("1999-01-01") == .string(MCPServer.protocolVersion))
    }

    @Test func batchesGetABatchBack() throws {
        let line = #"[{"jsonrpc":"2.0","id":1,"method":"ping"},{"jsonrpc":"2.0","method":"notifications/initialized"},{"jsonrpc":"2.0","id":2,"method":"ping"}]"#
        let reply = try JSONValue.parse(try #require(server.handle(line: Data(line.utf8))))
        #expect(reply.array?.map { $0["id"] } == [1, 2])
    }

    @Test func outputIsOneLinePerMessage() throws {
        // Descriptions contain newlines in source; on the wire they must be escaped.
        let reply = try #require(server.handle(line: Data(#"{"jsonrpc":"2.0","id":1,"method":"tools/list"}"#.utf8)))
        #expect(!reply.contains(0x0A))
    }

    @Test func lineBufferHandlesSplitsCRLFAndTrailingData() {
        var buffer = LineBuffer()
        #expect(buffer.append(Data("ab".utf8)).isEmpty)
        #expect(buffer.append(Data("c\r\nd\n\ne".utf8)) == [Data("abc".utf8), Data("d".utf8), Data()])
        #expect(buffer.flush() == Data("e".utf8))
        #expect(buffer.flush() == nil)
    }
}
