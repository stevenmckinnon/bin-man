# Homebrew cask for Bin Man. Not published yet; scripts/release.sh keeps version and sha256 current.
cask "bin-man" do
  version "0.12.0"
  sha256 "58c5e8d31e87ff16218f976530066ef5cb251d5b55f12c7c167ad34d5a8ef0a0"

  url "https://github.com/stevenmckinnon/bin-man/releases/download/v#{version}/Bin-Man-#{version}.dmg"
  name "Bin Man"
  desc "Pixel-art hermit crab who finds files you can safely bin"
  homepage "https://thebinman.app"

  livecheck do
    url :url
    strategy :github_latest
  end

  # Sparkle updates it in place.
  auto_updates true
  depends_on macos: ">= :sonoma"

  app "Bin Man.app"

  uninstall quit: "uk.co.stevenmckinnon.binman"

  zap trash: [
    "~/Library/Application Support/BinMan",
    "~/Library/Caches/uk.co.stevenmckinnon.binman",
    "~/Library/Caches/uk.co.stevenmckinnon.binman.sparkle",
    "~/Library/HTTPStorages/uk.co.stevenmckinnon.binman",
    "~/Library/HTTPStorages/uk.co.stevenmckinnon.binman.binarycookies",
    "~/Library/Preferences/uk.co.stevenmckinnon.binman.plist",
    "~/Library/Saved Application State/uk.co.stevenmckinnon.binman.savedState",
  ]
end
