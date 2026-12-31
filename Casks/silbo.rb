# Homebrew cask. This repository doubles as a tap:
#   brew tap gotzonza/silbo https://github.com/gotzonza/silbo
#   brew install --cask silbo
# scripts/release.sh updates `version` and `sha256` on every release.
cask "silbo" do
  version "0.1.0"
  sha256 "a8a46dfb9891c4594631744620037b070821d1cc29ab1b9880f7bab66d08c9ee"

  url "https://github.com/gotzonza/silbo/releases/download/v#{version}/Silbo-#{version}.dmg"
  name "Silbo"
  desc "Private, on-device dictation that barely touches your RAM"
  homepage "https://github.com/gotzonza/silbo"

  livecheck do
    url :url
    strategy :github_latest
  end

  auto_updates true
  depends_on arch: :arm64
  depends_on macos: :sonoma

  app "Silbo.app"

  uninstall quit: "dev.silbo.Silbo"

  zap trash: [
    "~/Library/Application Support/Silbo",
    "~/Library/Caches/dev.silbo.Silbo",
    "~/Library/HTTPStorages/dev.silbo.Silbo",
    "~/Library/Preferences/dev.silbo.Silbo.plist",
  ]
end
