import AppKit
import CoreGraphics
import Foundation

struct DisplayModeOption {
    let cgMode: CGDisplayMode
    let width: Int
    let height: Int
    let pixelWidth: Int
    let pixelHeight: Int
    let refreshRate: Double
    let isHiDPI: Bool
    let isCurrent: Bool

    var resolutionLabel: String {
        "\(width) × \(height)"
    }

    var detailLabel: String {
        var parts: [String] = []
        if isHiDPI {
            parts.append("HiDPI")
        }
        if refreshRate > 0 {
            let rounded = Int(refreshRate.rounded())
            parts.append("\(rounded) Hz")
        }
        if parts.isEmpty {
            return resolutionLabel
        }
        return "\(resolutionLabel)  (\(parts.joined(separator: ", ")))"
    }
}

struct DisplayInfo {
    let id: CGDirectDisplayID
    let name: String
    let isBuiltIn: Bool
    let isMain: Bool
    let currentMode: DisplayModeOption?
    let hiDPIModes: [DisplayModeOption]
    let standardModes: [DisplayModeOption]

    var currentSummary: String {
        guard let mode = currentMode else { return "Unknown" }
        return mode.isHiDPI ? "\(mode.width)×\(mode.height) HiDPI" : "\(mode.width)×\(mode.height)"
    }
}

enum DisplayError: LocalizedError {
    case beginConfigFailed(CGError)
    case configureModeFailed(CGError)
    case completeConfigFailed(CGError)

    var errorDescription: String? {
        switch self {
        case .beginConfigFailed(let err):
            return "Failed to begin display configuration (CGError \(err.rawValue))."
        case .configureModeFailed(let err):
            return "Failed to apply selected display mode (CGError \(err.rawValue))."
        case .completeConfigFailed(let err):
            return "Failed to commit display configuration (CGError \(err.rawValue))."
        }
    }
}

@MainActor
final class DisplayManager {
    func listDisplays() -> [DisplayInfo] {
        var displayCount: UInt32 = 0
        guard CGGetOnlineDisplayList(0, nil, &displayCount) == .success, displayCount > 0 else {
            return []
        }

        var displayIDs = [CGDirectDisplayID](repeating: 0, count: Int(displayCount))
        guard CGGetOnlineDisplayList(displayCount, &displayIDs, &displayCount) == .success else {
            return []
        }

        let screenNames = mapScreenNames()
        var externalIndex = 1

        var displays: [DisplayInfo] = displayIDs.prefix(Int(displayCount)).map { displayID in
            let isBuiltIn = CGDisplayIsBuiltin(displayID) != 0
            let isMain = CGDisplayIsMain(displayID) != 0

            let name: String
            if let localized = screenNames[displayID], !localized.isEmpty {
                name = localized
            } else if isBuiltIn {
                name = "Built-in Display"
            } else {
                name = "External Display \(externalIndex)"
                externalIndex += 1
            }

            let (currentOption, hiDPIModes, standardModes) = collectModes(for: displayID)

            return DisplayInfo(
                id: displayID,
                name: name,
                isBuiltIn: isBuiltIn,
                isMain: isMain,
                currentMode: currentOption,
                hiDPIModes: hiDPIModes,
                standardModes: standardModes
            )
        }

        // External displays first, then built-in; within each group, main display first, then by name.
        displays.sort { lhs, rhs in
            if lhs.isBuiltIn != rhs.isBuiltIn {
                return !lhs.isBuiltIn
            }
            if lhs.isMain != rhs.isMain {
                return lhs.isMain
            }
            if lhs.name != rhs.name {
                return lhs.name.localizedCaseInsensitiveCompare(rhs.name) == .orderedAscending
            }
            return lhs.id < rhs.id
        }

        return displays
    }

    func applyMode(_ mode: CGDisplayMode, to displayID: CGDirectDisplayID) throws {
        var config: CGDisplayConfigRef?
        let beginStatus = CGBeginDisplayConfiguration(&config)
        guard beginStatus == .success, let config else {
            throw DisplayError.beginConfigFailed(beginStatus)
        }

        let configureStatus = CGConfigureDisplayWithDisplayMode(config, displayID, mode, nil)
        guard configureStatus == .success else {
            CGCancelDisplayConfiguration(config)
            throw DisplayError.configureModeFailed(configureStatus)
        }

        let completeStatus = CGCompleteDisplayConfiguration(config, .permanently)
        guard completeStatus == .success else {
            throw DisplayError.completeConfigFailed(completeStatus)
        }
    }

    private func mapScreenNames() -> [CGDirectDisplayID: String] {
        var result: [CGDirectDisplayID: String] = [:]
        let key = NSDeviceDescriptionKey("NSScreenNumber")
        for screen in NSScreen.screens {
            if let number = screen.deviceDescription[key] as? NSNumber {
                result[CGDirectDisplayID(number.uint32Value)] = screen.localizedName
            }
        }
        return result
    }

    private func collectModes(
        for displayID: CGDirectDisplayID
    ) -> (current: DisplayModeOption?, hiDPI: [DisplayModeOption], standard: [DisplayModeOption]) {
        let currentCGMode = CGDisplayCopyDisplayMode(displayID)
        let currentModeID = currentCGMode?.ioDisplayModeID
        let currentRefresh = currentCGMode?.refreshRate ?? 0

        // Include HiDPI ("scaled") modes, which are hidden from the default list on non-Retina panels.
        let options: CFDictionary = [
            kCGDisplayShowDuplicateLowResolutionModes: kCFBooleanTrue as Any
        ] as CFDictionary
        let rawModes = (CGDisplayCopyAllDisplayModes(displayID, options) as? [CGDisplayMode]) ?? []

        // Native pixel width: mode flagged native (0x02000000), else widest non-HiDPI mode.
        let nativeFlag: UInt32 = 0x0200_0000
        let nativePixelWidth: Int = rawModes.first(where: { $0.ioFlags & nativeFlag != 0 })?.pixelWidth
            ?? rawModes.filter { $0.pixelWidth == $0.width }.map { $0.pixelWidth }.max()
            ?? 0

        struct ModeKey: Hashable {
            let width: Int
            let height: Int
            let isHiDPI: Bool
        }

        var bestByKey: [ModeKey: CGDisplayMode] = [:]

        for mode in rawModes {
            guard mode.isUsableForDesktopGUI() else { continue }
            guard mode.width > 0, mode.height > 0 else { continue }

            let isHiDPI = mode.pixelWidth > mode.width || mode.pixelHeight > mode.height
            let key = ModeKey(width: mode.width, height: mode.height, isHiDPI: isHiDPI)

            if let existing = bestByKey[key] {
                if isBetterCandidate(mode, than: existing, currentModeID: currentModeID, preferredRefresh: currentRefresh) {
                    bestByKey[key] = mode
                }
            } else {
                bestByKey[key] = mode
            }
        }

        var hiDPI: [DisplayModeOption] = []
        var standard: [DisplayModeOption] = []
        var matchedCurrent: DisplayModeOption?

        for (key, mode) in bestByKey {
            let isCurrent: Bool
            if let currentCGMode {
                isCurrent = mode.ioDisplayModeID == currentCGMode.ioDisplayModeID
                    || (mode.width == currentCGMode.width
                        && mode.height == currentCGMode.height
                        && mode.pixelWidth == currentCGMode.pixelWidth
                        && mode.pixelHeight == currentCGMode.pixelHeight)
            } else {
                isCurrent = false
            }

            let option = DisplayModeOption(
                cgMode: mode,
                width: mode.width,
                height: mode.height,
                pixelWidth: mode.pixelWidth,
                pixelHeight: mode.pixelHeight,
                refreshRate: mode.refreshRate,
                isHiDPI: key.isHiDPI,
                isCurrent: isCurrent
            )

            if isCurrent {
                matchedCurrent = option
            }

            if key.isHiDPI {
                hiDPI.append(option)
            } else {
                standard.append(option)
            }
        }

        let sortDescending: (DisplayModeOption, DisplayModeOption) -> Bool = { lhs, rhs in
            if lhs.width != rhs.width {
                return lhs.width > rhs.width
            }
            return lhs.height > rhs.height
        }

        hiDPI.sort(by: sortDescending)
        standard.sort(by: sortDescending)

        // Fixed preset list requested by the user. Used (as 1:1 modes) on any display that supports
        // at least one of these; other displays fall back to the heuristic below.
        // Prefer the HiDPI (scaled, downsampled) variant of each size: that's what System Settings
        // applies and it is much sharper than a 1:1 mode upscaled by the display. Fall back to the
        // 1:1 mode where no HiDPI variant exists (e.g. native 3840x2160).
        let presetSizes: [(Int, Int)] = [(3840, 2160), (3360, 1890), (3008, 1692), (2560, 1440)]
        let presetModes: [DisplayModeOption] = presetSizes.compactMap { size in
            hiDPI.first { $0.width == size.0 && $0.height == size.1 }
                ?? standard.first { $0.width == size.0 && $0.height == size.1 }
        }
        if !presetModes.isEmpty {
            let hiDPIPreset = presetModes.filter { $0.isHiDPI }
            let standardPreset = presetModes.filter { !$0.isHiDPI }
            return (matchedCurrent, hiDPIPreset, standardPreset)
        }

        // Approximate System Settings' scaled list: HiDPI modes between 1/3 and 2/3 of the
        // native pixel width, plus the native (1:1) mode. Always keep the active mode.
        if nativePixelWidth > 0 {
            let lower = Double(nativePixelWidth) / 3.0 - 1
            let upper = Double(nativePixelWidth) * 2.0 / 3.0 + 1
            let hasHiDPI = !hiDPI.isEmpty
            hiDPI = hiDPI.filter { $0.isCurrent || (Double($0.width) >= lower && Double($0.width) <= upper) }
            if hasHiDPI {
                standard = standard.filter { $0.isCurrent || $0.pixelWidth == nativePixelWidth }
            }
        }

        if matchedCurrent == nil, let currentCGMode {
            let isHiDPI = currentCGMode.pixelWidth > currentCGMode.width
                || currentCGMode.pixelHeight > currentCGMode.height
            matchedCurrent = DisplayModeOption(
                cgMode: currentCGMode,
                width: currentCGMode.width,
                height: currentCGMode.height,
                pixelWidth: currentCGMode.pixelWidth,
                pixelHeight: currentCGMode.pixelHeight,
                refreshRate: currentCGMode.refreshRate,
                isHiDPI: isHiDPI,
                isCurrent: true
            )
        }

        return (matchedCurrent, hiDPI, standard)
    }

    private func isBetterCandidate(
        _ candidate: CGDisplayMode,
        than existing: CGDisplayMode,
        currentModeID: Int32?,
        preferredRefresh: Double
    ) -> Bool {
        // Always keep the currently active mode if present.
        if let currentModeID {
            if candidate.ioDisplayModeID == currentModeID { return true }
            if existing.ioDisplayModeID == currentModeID { return false }
        }

        // Prefer matching the monitor's current refresh rate if known.
        if preferredRefresh > 0 {
            let candMatches = abs(candidate.refreshRate - preferredRefresh) < 1.0
            let existMatches = abs(existing.refreshRate - preferredRefresh) < 1.0
            if candMatches != existMatches {
                return candMatches
            }
        }

        // Otherwise prefer the higher refresh rate.
        if candidate.refreshRate != existing.refreshRate {
            return candidate.refreshRate > existing.refreshRate
        }

        // Tie-breaker: higher backing pixel resolution.
        if candidate.pixelWidth != existing.pixelWidth {
            return candidate.pixelWidth > existing.pixelWidth
        }

        return candidate.ioDisplayModeID < existing.ioDisplayModeID
    }
}
