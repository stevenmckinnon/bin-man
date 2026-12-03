# Homebrew cask for Bin Man. scripts/release.sh keeps version and sha256 current, and publishes it (without
# this comment) to stevenmckinnon/homebrew-tap as Casks/bin-man.rb.
cask "bin-man" do
  version "0.16.0"
  sha256 "21fda36c2c83acefa5f8b3104c55e1ef41ec317dc7e7e30b24a98b9cdeee3d18"

  url "https://github.com/stevenmckinnon/bin-man/releases/download/v#{version}/Bin-Man-#{version}.dmg"
  name "Bin Man"
  desc "Pixel-art hermit crab who finds files you can safely bin"
  homepage "https://thebinman.app/"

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
