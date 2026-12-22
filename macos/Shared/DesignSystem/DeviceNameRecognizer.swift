import Foundation

/// Pure, deterministic, offline peripheral model-name recognizer shared across `OmniBattery.app`
/// and `OmniBatteryWidgetExtension`.
///
/// Strips OEM MCU/radio chip vendor prefixes (`Compx`, `BY Tech`, `Sinowealth`, `SONiX`, `Telink`,
/// `Beken`, `Holtek`, `Semico`), removes BLE multi-host channel/version suffixes (such as
/// `"AULA-S99-5.2-1"` -> `"AULA S99"` and `"AULA-F87Pro 5.0"` -> `"AULA F87Pro"`), extracts
/// unambiguous cross-transport `"0xVID:0xPID"` model mappings from `SPBluetoothDataType -json`,
/// and pre-fills human-readable model names for inline renaming and unknown 2.4GHz receiver scans.
///
/// All operations are pure value-type transformations with zero global mutable state (`Sendable`).
public enum DeviceNameRecognizer: Sendable {
    private static let oemChipVendors: [String] = [
        "nordic semiconductor",
        "sinowealth",
        "weltrend",
        "by tech",
        "evision",
        "holtek",
        "nordic",
        "pixart",
        "semico",
        "telink",
        "beken",
        "compx",
        "sonix",
    ]

    private static let knownHyphenatedBrands: Set<String> = [
        "aula",
        "vgn",
        "vxe",
        "atk",
        "mchose",
        "rk",
        "ajazz",
        "keychron",
        "nuphy",
        "lofree",
        "akko",
        "monsgeek",
        "rapoo",
        "darmoshark",
        "machenike",
        "thunderobot",
        "redragon",
        "logitech",
        "razer",
        "edifier",
        "cherry",
        "pulsar",
        "lamzu",
        "zowie",
        "wlmouse",
        "kysona",
        "hecate",
    ]

    private static let strippableReceiverSuffixes: [String] = [
        " 2.4g wireless receiver",
        " 2.4g wireless dongle",
        " 2.4g wireless adapter",
        " wireless receiver",
        " wireless adapter",
        " wireless dongle",
        " 2.4g receiver",
        " 2.4g dongle",
        " usb receiver",
        " 1k receiver",
        " 2k receiver",
        " 4k receiver",
        " 8k receiver",
        " 1k dongle",
        " 2k dongle",
        " 4k dongle",
        " 8k dongle",
    ]

    private static let strippableParenTags: [String] = [
        " (dongle)",
        " (cable)",
        " (wired)",
        " (wireless)",
        " (receiver)",
        " (2.4g)",
        " (ble)",
    ]

    private static let knownVendorBrands: [UInt16: String] = [
        0x046A: "CHERRY",
        0x046D: "Logitech",
        0x054C: "Sony",
        0x057E: "Nintendo",
        0x0B05: "ASUS ROG",
        0x1038: "SteelSeries",
        0x1532: "Razer",
        0x1B1C: "Corsair",
        0x2023: "MCHOSE",
        0x2DC8: "8BitDo",
        0x3367: "Endgame Gear",
        0x3434: "Keychron",
        0x3554: "VGN",
        0x36A7: "WLmouse",
        0x3710: "Pulsar",
        0x373B: "ATK",
        0x373E: "LAMZU",
        0x37B0: "LAMZU",
        0x3837: "MCHOSE",
        0x391D: "VGN",
    ]

    // MARK: - Hardware Name Cleaning

    /// Cleans a raw USB or Bluetooth device name into a concise user-facing peripheral model name.
    ///
    /// Preserves user-personalized Apple names (e.g. `"鏡妖的AirPods Pro"`, `"Alex's iPhone"`) and
    /// already-clean product editions (e.g. `"EDIFIER W820NB 双金标版"`, `"WH-1000XM5"`).
    ///
    /// - Parameters:
    ///   - rawName: Raw hardware display string reported by IOKit, Bluetooth, or USB HID.
    ///   - category: Optional semantic device category hint.
    ///   - transport: Optional underlying transport hint.
    /// - Returns: Cleaned model display name, or trimmed `rawName` if already clean or generic-only.
    public static func cleanHardwareName(
        _ rawName: String,
        category: DeviceCategory? = nil,
        transport: TransportKind? = nil
    ) -> String {
        _ = category
        _ = transport
        let normalized = collapseWhitespace(rawName)
        guard !normalized.isEmpty else { return normalized }

        if isUserPersonalizedName(normalized) {
            return normalized
        }

        var current = stripLeadingOEMVendor(from: normalized)
        current = stripBluetoothProtocolAndSlotSuffixes(from: current)
        current = normalizeBrandModelHyphen(in: current)
        current = stripRedundantReceiverSuffixes(from: current)
        let final = collapseWhitespace(current)
        return final.isEmpty ? normalized : final
    }

    /// Resolves the best display name for `device` by combining `recognizedCatalog` cross-transport
    /// hints (`device.id` and `"0xVID:0xPID"`) with `cleanHardwareName`.
    ///
    /// - Parameters:
    ///   - device: Normalized hardware battery snapshot.
    ///   - recognizedCatalog: Optional map of `device.id` or canonical `"0xVID:0xPID"` to model names.
    /// - Returns: Clean recognized model name when available, falling back to `device.displayName`.
    public static func resolvedDisplayName(
        for device: UnifiedDeviceSnapshot,
        recognizedCatalog: [String: String] = [:]
    ) -> String {
        if let direct = recognizedCatalog[device.id]?.trimmingCharacters(in: .whitespacesAndNewlines),
           !direct.isEmpty {
            return direct
        }

        let selfCleaned = cleanHardwareName(
            device.displayName,
            category: device.category,
            transport: device.transport
        )

        if let vidPid = extractVidPidHex(fromDeviceID: device.id),
           let crossTransport = recognizedCatalog[vidPid]?.trimmingCharacters(in: .whitespacesAndNewlines),
           !crossTransport.isEmpty,
           specificityScore(of: crossTransport) > specificityScore(of: selfCleaned) {
            return crossTransport
        }

        return selfCleaned.isEmpty ? device.displayName : selfCleaned
    }

    /// Produces an auto-recognized device name to pre-fill when scanning or binding an unknown
    /// 2.4GHz Vendor-Defined HID receiver candidate.
    ///
    /// - Parameters:
    ///   - rawProductName: Raw USB product string reported by the candidate receiver.
    ///   - vidPidHex: Receiver USB identifier formatted as `"0xVID:0xPID"`.
    ///   - category: Inferred peripheral category.
    ///   - recognizedCatalog: Persisted cross-transport `"0xVID:0xPID" -> modelName` lookup dictionary.
    ///   - language: Active UI display language used when synthesizing a brand + category fallback.
    /// - Returns: Best recognized device label suitable for pre-filling the bind input field.
    public static func recognizeScannerCandidateName(
        rawProductName: String,
        vidPidHex: String,
        category: DeviceCategory,
        recognizedCatalog: [String: String] = [:],
        language: ResolvedLanguage = .en
    ) -> String {
        if let canonical = normalizeVidPidHex(vidPidHex),
           let pairedModel = recognizedCatalog[canonical]?.trimmingCharacters(in: .whitespacesAndNewlines),
           !pairedModel.isEmpty {
            return pairedModel
        }

        let cleaned = cleanHardwareName(rawProductName, category: category, transport: .usb24g)
        if specificityScore(of: cleaned) > 0 {
            return cleaned
        }

        if let (vid, _) = parseVidPid(vidPidHex),
           let brand = knownVendorBrands[vid] {
            let categoryTitle = scannerCategoryNoun(for: category, language: language)
            return "\(brand) 2.4G \(categoryTitle)"
        }

        return cleaned.isEmpty ? collapseWhitespace(rawProductName) : cleaned
    }

    // MARK: - Cross-Transport SPBluetoothDataType VID:PID Catalog Extraction

    /// Extracts unambiguous canonical `"0xVID:0xPID" -> cleanModelName` mappings from raw
    /// `/usr/sbin/system_profiler SPBluetoothDataType -json` output across both connected and
    /// previously paired (`device_not_connected`) peripherals.
    ///
    /// Apple first-party Vendor IDs (`0x004C`, `0x05AC`) are intentionally excluded from cross-bus
    /// `0xVID:0xPID` aliasing because third-party Bluetooth keyboards routinely spoof `0x05AC:0x024F`.
    /// Any `0xVID:0xPID` mapped to two or more distinct model names is also omitted to guarantee
    /// zero cross-device mislabeling.
    ///
    /// - Parameter profilerJSON: Raw UTF-8 JSON stdout from `system_profiler SPBluetoothDataType -json`.
    /// - Returns: Collision-free `"0xVID:0xPID" -> cleanModelName` dictionary.
    public static func extractBluetoothVIDPIDCatalog(from profilerJSON: Data) -> [String: String] {
        guard let root = try? JSONSerialization.jsonObject(with: profilerJSON) as? [String: Any],
              let sections = root["SPBluetoothDataType"] as? [[String: Any]]
        else {
            return [:]
        }

        var resolved: [String: String] = [:]
        var ambiguousKeys = Set<String>()

        for section in sections {
            for listKey in ["device_connected", "device_not_connected"] {
                guard let entries = section[listKey] as? [[String: Any]] else { continue }
                for entry in entries {
                    for (rawDeviceName, rawPayload) in entry {
                        guard let info = rawPayload as? [String: Any],
                              let vid = parseProfilerHexUInt16(info["device_vendorID"]),
                              let pid = parseProfilerHexUInt16(info["device_productID"]),
                              vid != 0x004C,
                              vid != 0x05AC,
                              vid != 0x0000
                        else {
                            continue
                        }

                        let cleaned = cleanHardwareName(rawDeviceName)
                        guard specificityScore(of: cleaned) >= 2 else { continue }

                        let key = canonicalVidPidHex(vendorID: vid, productID: pid)
                        if ambiguousKeys.contains(key) {
                            continue
                        }
                        if let existing = resolved[key] {
                            if existing.caseInsensitiveCompare(cleaned) != .orderedSame {
                                resolved.removeValue(forKey: key)
                                ambiguousKeys.insert(key)
                            }
                        } else {
                            resolved[key] = cleaned
                        }
                    }
                }
            }
        }

        return resolved
    }

    // MARK: - Canonical VID:PID Utilities

    /// Formats a `(vendorID, productID)` pair into canonical uppercase `"0xVID:0xPID"`.
    public static func canonicalVidPidHex(vendorID: UInt16, productID: UInt16) -> String {
        String(format: "0x%04X:0x%04X", vendorID, productID)
    }

    /// Normalizes a `"0xVID:0xPID"` or `"VID:PID"` string into canonical uppercase `"0xVID:0xPID"`.
    public static func normalizeVidPidHex(_ raw: String) -> String? {
        guard let (vid, pid) = parseVidPid(raw) else { return nil }
        return canonicalVidPidHex(vendorID: vid, productID: pid)
    }

    /// Extracts canonical `"0xVID:0xPID"` from a Rust HID snapshot ID (`"hid:<vid>:<pid>[:serial]"`).
    public static func extractVidPidHex(fromDeviceID deviceID: String) -> String? {
        let parts = deviceID.split(separator: ":")
        guard parts.count >= 3,
              parts[0].lowercased() == "hid",
              let vid = UInt16(parts[1], radix: 16),
              let pid = UInt16(parts[2], radix: 16)
        else {
            return nil
        }
        return canonicalVidPidHex(vendorID: vid, productID: pid)
    }

    /// Evaluates specificity of `label`: `0` generic receiver/placeholder, `1` brand+category only,
    /// `2` concrete model identifier.
    public static func specificityScore(of label: String) -> Int {
        let cleaned = collapseWhitespace(label)
        guard !cleaned.isEmpty else { return 0 }
        let lower = cleaned.lowercased()

        let genericSet: Set<String> = [
            "unknown device",
            "usb device",
            "usb composite device",
            "usb input device",
            "wireless device",
            "2.4g device",
            "2.4g wireless device",
            "2.4g wireless receiver",
            "2.4g receiver",
            "2.4g dongle",
            "2.4g wireless dongle",
            "usb receiver",
            "wireless receiver",
            "wireless dongle",
            "2.4g mouse",
            "2.4g wireless mouse",
            "2.4g keyboard",
            "2.4g wireless keyboard",
            "2.4g 无线机械键盘",
            "2.4g 无线键盘",
            "2.4g 无线鼠标",
            "wireless mouse",
            "wireless keyboard",
            "wireless headset",
            "gaming mouse",
            "gaming keyboard",
            "gaming headset",
            "usb gaming mouse",
            "usb gaming keyboard",
            "dual mode product",
            "2.4g dual mode product",
        ]
        if genericSet.contains(lower)
            || lower.hasPrefix("usb hid ")
            || lower.hasPrefix("2.4g device ") {
            return 0
        }

        let tokens = lower.split(separator: " ").map(String.init)
        let categoryWords: Set<String> = [
            "mouse", "keyboard", "headset", "earbuds", "controller", "gamepad", "device", "product",
        ]
        if tokens.count == 2 && categoryWords.contains(tokens[1]) {
            return 1
        }
        if tokens.count == 3 && tokens[1] == "gaming" && categoryWords.contains(tokens[2]) {
            return 1
        }
        return 2
    }

    // MARK: - Internal String Rules

    private static func collapseWhitespace(_ raw: String) -> String {
        raw.replacingOccurrences(of: "\u{00A0}", with: " ")
            .components(separatedBy: .whitespacesAndNewlines)
            .filter { !$0.isEmpty }
            .joined(separator: " ")
    }

    private static func isUserPersonalizedName(_ text: String) -> Bool {
        if text.contains("'s ") || text.contains("’s ") {
            return true
        }
        // Chinese possessive ownership names like "鏡妖的AirPods Pro" / "鏡妖的Mac mini",
        // while NOT matching product edition suffixes such as "双金标版".
        if let range = text.range(of: "的") {
            let prefix = text[..<range.lowerBound]
            let suffix = text[range.upperBound...]
            if !prefix.isEmpty && !suffix.isEmpty {
                let lowerSuffix = suffix.lowercased()
                if lowerSuffix.contains("mac")
                    || lowerSuffix.contains("iphone")
                    || lowerSuffix.contains("ipad")
                    || lowerSuffix.contains("watch")
                    || lowerSuffix.contains("airpods")
                    || lowerSuffix.contains("beats")
                    || lowerSuffix.contains("pencil")
                    || lowerSuffix.contains("magic")
                    || lowerSuffix.contains("妙控") {
                    return true
                }
            }
        }
        return false
    }

    private static func stripLeadingOEMVendor(from text: String) -> String {
        let lower = text.lowercased()
        for oem in oemChipVendors where lower.hasPrefix(oem) {
            let idx = text.index(text.startIndex, offsetBy: oem.count)
            guard idx < text.endIndex else { continue }
            let sep = text[idx]
            if sep == " " || sep == "-" || sep == "_" {
                let remainder = String(text[text.index(after: idx)...]).trimmingCharacters(in: .whitespaces)
                if !remainder.isEmpty {
                    return remainder
                }
            }
        }
        return text
    }

    private static func stripBluetoothProtocolAndSlotSuffixes(from text: String) -> String {
        var current = text

        // 1. BLE version + multi-host channel slot suffix: "-5.2-1", "-5.0-2", "_5.1_3", " 5.0-1".
        current = replacingTrailingPattern(
            in: current,
            pattern: #"[-_ ](?:3|4|5)\.[0-4][-_ ][1-9]$"#
        )

        // 2. Explicit BT/BLE transport suffix: "-BT1", " BT5.0", "_BLE", "-BLE", " (BLE)", " BLE".
        current = replacingTrailingPattern(
            in: current,
            pattern: #"(?i)(?:[-_ ]bt\s*[1-5](?:\.[0-4])?|[-_ ]ble|\s*\(ble\))$"#
        )

        // 3. Trailing Bluetooth version (" 5.0", "-5.0", " 5.2", " 3.0") when stem already has a model token.
        if let candidate = matchTrailingRemoved(
            in: current,
            pattern: #"[-_ ](?:3|4|5)\.[0-4]$"#
        ), stemHasModelIdentifier(candidate) {
            current = candidate
        }

        // 4. Trailing multi-host channel slot ("-1", "-2", "-3") ONLY on multi-word models
        // ("Keychron K8 Pro-1") or known brand-hyphen-model ("AULA-S99-1").
        if let candidate = matchTrailingRemoved(
            in: current,
            pattern: #"-[1-3]$"#
        ), isMultiHostSlotCandidateStem(candidate) {
            current = candidate
        }

        return current
    }

    private static func replacingTrailingPattern(in text: String, pattern: String) -> String {
        guard let candidate = matchTrailingRemoved(in: text, pattern: pattern),
              isMeaningfulStem(candidate)
        else {
            return text
        }
        return candidate
    }

    private static func matchTrailingRemoved(in text: String, pattern: String) -> String? {
        guard let range = text.range(of: pattern, options: .regularExpression) else {
            return nil
        }
        let stem = String(text[..<range.lowerBound]).trimmingCharacters(in: .whitespaces)
        return stem.isEmpty ? nil : stem
    }

    private static func stemHasModelIdentifier(_ stem: String) -> Bool {
        let hasDigit = stem.unicodeScalars.contains { CharacterSet.decimalDigits.contains($0) }
        if hasDigit {
            return true
        }
        let words = stem.split(whereSeparator: { $0 == " " || $0 == "-" })
        return words.count >= 2
    }

    private static func isMultiHostSlotCandidateStem(_ stem: String) -> Bool {
        if stem.contains(" ") {
            let tokens = stem.split(separator: " ")
            return tokens.count >= 2
        }
        let hyphenParts = stem.split(separator: "-", maxSplits: 1)
        if hyphenParts.count == 2 {
            let first = hyphenParts[0].lowercased()
            let secondHasDigit = hyphenParts[1].unicodeScalars.contains {
                CharacterSet.decimalDigits.contains($0)
            }
            return knownHyphenatedBrands.contains(first) && secondHasDigit
        }
        return false
    }

    private static func normalizeBrandModelHyphen(in text: String) -> String {
        guard let dashIndex = text.firstIndex(of: "-") else { return text }
        let prefix = String(text[..<dashIndex]).trimmingCharacters(in: .whitespaces)
        let suffix = String(text[text.index(after: dashIndex)...]).trimmingCharacters(in: .whitespaces)
        guard !prefix.isEmpty,
              !suffix.isEmpty,
              !prefix.contains(" "),
              knownHyphenatedBrands.contains(prefix.lowercased())
        else {
            return text
        }
        return "\(prefix) \(suffix)"
    }

    private static func stripRedundantReceiverSuffixes(from text: String) -> String {
        var cur = collapseWhitespace(text)
        guard !cur.isEmpty else { return cur }

        let lowerFull = cur.lowercased()
        if lowerFull.contains("hyperpolling wireless dongle")
            || lowerFull.contains("mouse dock pro")
            || lowerFull.contains("rog omni receiver") {
            return cur
        }

        var changed = true
        while changed {
            changed = false
            let lower = cur.lowercased()
            for tag in strippableParenTags where lower.hasSuffix(tag) {
                let candidate = String(cur.dropLast(tag.count)).trimmingCharacters(in: .whitespaces)
                if isMeaningfulStem(candidate) {
                    cur = candidate
                    changed = true
                    break
                }
            }
        }

        let lower = cur.lowercased()
        for suffix in strippableReceiverSuffixes where lower.hasSuffix(suffix) {
            let candidate = String(cur.dropLast(suffix.count)).trimmingCharacters(in: .whitespaces)
            if isMeaningfulStem(candidate) {
                return candidate
            }
        }

        return cur
    }

    private static func isMeaningfulStem(_ stem: String) -> Bool {
        let trimmed = stem.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count >= 2 else { return false }
        let bareTokens: Set<String> = [
            "2.4g", "2.4ghz", "usb", "wireless", "gaming", "mouse", "keyboard",
            "headset", "earbuds", "controller", "gamepad", "device", "receiver",
            "dongle", "adapter", "unknown", "dual mode",
        ]
        return !bareTokens.contains(trimmed.lowercased())
    }

    private static func parseVidPid(_ raw: String) -> (UInt16, UInt16)? {
        let parts = raw.split(separator: ":")
        guard parts.count == 2,
              let vid = parseHexToken(String(parts[0])),
              let pid = parseHexToken(String(parts[1]))
        else {
            return nil
        }
        return (vid, pid)
    }

    private static func parseHexToken(_ raw: String) -> UInt16? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let stripped = (trimmed.hasPrefix("0x") || trimmed.hasPrefix("0X"))
            ? String(trimmed.dropFirst(2))
            : trimmed
        return UInt16(stripped, radix: 16)
    }

    private static func parseProfilerHexUInt16(_ rawValue: Any?) -> UInt16? {
        if let num = rawValue as? NSNumber {
            let intVal = num.intValue
            return (0...Int(UInt16.max)).contains(intVal) ? UInt16(intVal) : nil
        }
        if let text = rawValue as? String {
            let firstWord = text.split(whereSeparator: \.isWhitespace).first.map(String.init) ?? text
            if firstWord.lowercased().hasPrefix("0x") {
                return parseHexToken(firstWord)
            }
            if let dec = UInt16(firstWord, radix: 10) {
                return dec
            }
            return parseHexToken(firstWord)
        }
        return nil
    }

    private static func scannerCategoryNoun(
        for category: DeviceCategory,
        language: ResolvedLanguage
    ) -> String {
        switch category {
        case .keyboard:
            return OmniL10n.text(zh: "无线键盘", en: "Wireless Keyboard", language: language)
        case .headset, .earbuds:
            return OmniL10n.text(zh: "无线耳机", en: "Wireless Headset", language: language)
        case .controller:
            return OmniL10n.text(zh: "无线手柄", en: "Wireless Controller", language: language)
        case .trackpad:
            return OmniL10n.text(zh: "无线触控板", en: "Wireless Trackpad", language: language)
        default:
            return OmniL10n.text(zh: "无线鼠标", en: "Wireless Mouse", language: language)
        }
    }
}
