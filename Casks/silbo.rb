# Homebrew cask. This repository doubles as a tap:
#   brew tap gotzonza/silbo https://github.com/gotzonza/silbo
#   brew trust --cask gotzonza/silbo/silbo
#   brew install --cask silbo
# scripts/release.sh updates `version` and `sha256` on every release.
cask "silbo" do
  version "0.2.1"
  sha256 "43051d05f04a30d631ed29bb9eefa5aa90c6c38d2055003ba3ec1b84f00f649e"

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
