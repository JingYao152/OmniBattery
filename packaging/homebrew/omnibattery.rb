cask "omnibattery" do
  version "0.1.4"
  sha256 "aacf5599d7dfb08e67f4ce5eee59f0d305077fe4953389997a53b99dcd26642f"

  url "https://github.com/JingYao152/OmniBattery/releases/download/v#{version}/OmniBattery-#{version}-macos.zip"
  name "OmniBattery"
  desc "Unified Apple ecosystem, Bluetooth, and 2.4GHz wireless HID battery monitor"
  homepage "https://github.com/JingYao152/OmniBattery"

  livecheck do
    url :url
    regex(/^v?(\d+(?:\.\d+)+)$/i)
    strategy :github_releases do |json, regex|
      json.map do |release|
        next if release["draft"]

        release["tag_name"]&.[](regex, 1)
      end
    end
  end

  depends_on macos: :sonoma

  app "OmniBattery.app"

  uninstall quit: "com.jingyao.omnibattery"

  zap trash: [
    "~/Library/Application Support/OmniBattery",
    "~/Library/Caches/com.jingyao.omnibattery",
    "~/Library/Group Containers/group.com.jingyao.omnibattery",
    "~/Library/Preferences/com.jingyao.omnibattery.plist",
    "~/Library/Saved Application State/com.jingyao.omnibattery.savedState",
  ]

  caveats <<~EOS
    OmniBattery #{version} is currently distributed without Apple notarization.
    If macOS Gatekeeper blocks first launch, clear the quarantine attribute once:
      xattr -cr "#{appdir}/OmniBattery.app"
  EOS
end
