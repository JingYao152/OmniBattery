cask "omnibattery" do
  version "0.1.0"
  sha256 :no_check

  url "https://github.com/JingYao152/OmniBattery/releases/download/v#{version}/OmniBattery-#{version}-macos.zip"
  name "OmniBattery"
  desc "Unified Apple ecosystem, Bluetooth, and 2.4GHz wireless HID battery monitor"
  homepage "https://github.com/JingYao152/OmniBattery"

  depends_on macos: ">= :sonoma"

  app "OmniBattery.app"

  zap trash: [
    "~/Library/Application Support/OmniBattery",
    "~/Library/Group Containers/group.com.jingyao.omnibattery",
    "~/Library/Preferences/com.jingyao.omnibattery.plist",
  ]
end
