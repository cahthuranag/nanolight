cask "nanolight" do
  version "0.2.17"
  sha256 "910f2c7a90b938f108871173b474da122aaa0ead6d205cf756b9b1e55816efc6"

  url "https://github.com/justrach/nanolight/releases/download/v#{version}/nanolight-macos-arm64.dmg"
  name "Nanolight"
  desc "Keyboard launcher for apps, math, search and Raycast extensions"
  homepage "https://github.com/justrach/nanolight"

  livecheck do
    url :url
    strategy :github_latest
  end

  # The app updates itself; brew only installs it the first time.
  auto_updates true
  depends_on arch: :arm64
  depends_on macos: :tahoe

  app "Nanolight.app"
end
