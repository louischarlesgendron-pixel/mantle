# Homebrew cask template for a future tap (github.com/louischarlesgendron-pixel/homebrew-mantle,
# file Casks/mantle.rb). scripts/release.sh prints the version and sha256 to paste below.
cask "mantle" do
  version "0.0.0"
  sha256 "REPLACE_WITH_SHA256_OF_Mantle.zip"

  url "https://github.com/louischarlesgendron-pixel/mantle/releases/download/v#{version}/Mantle.zip"
  name "Mantle"
  desc "Menu bar toolkit: system monitor, fan control, clipboard, window snapping"
  homepage "https://github.com/louischarlesgendron-pixel/mantle"

  depends_on macos: ">= :sonoma"

  app "Mantle.app"

  zap trash: [
    "~/Library/Application Support/Mantle",
    "~/Library/Preferences/app.mantle.Mantle.plist",
  ]
end
