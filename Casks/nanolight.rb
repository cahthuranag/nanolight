cask "nanolight" do
  version "0.2.18"
  sha256 "d1467b42687f0bb2fcfe7877f4a08c24b27725c11eafe05e209ff16284edbcac"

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
