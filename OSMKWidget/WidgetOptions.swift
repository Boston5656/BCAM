import AppIntents
import WidgetKit

// Everything you can pick in Edit Widget (hold the widget → Edit Widget).

enum WShell: String, AppEnum {
    case black, red, grey, white, blue, carbonGloss, carbonMatte, triWRB, blkRedOrg, blkYelGry, whtBluYel, gryOrgBlk, nvyRedWht, olvOrgBlk, whtRedGry, blkCynWht
    static var typeDisplayRepresentation: TypeDisplayRepresentation = "Shell colour"
    static var caseDisplayRepresentations: [WShell: DisplayRepresentation] = [
        .black: "Black", .red: "Red", .grey: "Grey", .white: "White", .blue: "Blue",
        .carbonGloss: "Carbon (gloss)", .carbonMatte: "Carbon (matte)",
        .triWRB: "White · Blue · Red", .blkRedOrg: "Black · Red · Orange", .blkYelGry: "Black · Yellow · Grey",
        .whtBluYel: "White · Blue · Yellow", .gryOrgBlk: "Grey · Orange · Black", .nvyRedWht: "Navy · Red · White",
        .olvOrgBlk: "Olive · Orange · Black", .whtRedGry: "White · Red · Grey", .blkCynWht: "Black · Cyan · White"]
    var carbon: Bool { self == .carbonGloss || self == .carbonMatte }
    /// A = sides, B = bars, C = cut faces / third colour (hex).
    var colours: [UInt32] {
        switch self {
        case .black: return [0x1b1c1f, 0x1b1c1f, 0x2a2c30]
        case .red: return [0xc62828, 0xc62828, 0xa51f22]
        case .grey: return [0x8b9096, 0x8b9096, 0x6f747a]
        case .white: return [0xe8e9eb, 0xe8e9eb, 0xcfd2d6]
        case .blue: return [0x1d4fa6, 0x1d4fa6, 0x173f86]
        case .carbonGloss, .carbonMatte: return [0x121212, 0x121212, 0x262626]
        case .triWRB: return [0xecedef, 0x1f4aa0, 0xc8262a]
        case .blkRedOrg: return [0x1b1c1f, 0xc62828, 0xff7a1a]
        case .blkYelGry: return [0x1b1c1f, 0xf2c318, 0x7d8288]
        case .whtBluYel: return [0xecedef, 0x1f4aa0, 0xf2c318]
        case .gryOrgBlk: return [0x8b9096, 0xff7a1a, 0x1b1c1f]
        case .nvyRedWht: return [0x1a2a52, 0xc62828, 0xecedef]
        case .olvOrgBlk: return [0x5d6a3a, 0xff7a1a, 0x1b1c1f]
        case .whtRedGry: return [0xecedef, 0xc62828, 0x6f747a]
        case .blkCynWht: return [0x1b1c1f, 0x19b6c9, 0xecedef]
        }
    }
}

enum WShape: String, AppEnum {
    case mecha, smooth
    static var typeDisplayRepresentation: TypeDisplayRepresentation = "Shape"
    static var caseDisplayRepresentations: [WShape: DisplayRepresentation] = [.mecha: "Mecha (pockets and ledges)", .smooth: "Smooth"]
}

enum WPattern: String, AppEnum {
    case bars, block, half, split, diagonal, stripe, chevron, corners, frame
    static var typeDisplayRepresentation: TypeDisplayRepresentation = "Colour pattern"
    static var caseDisplayRepresentations: [WPattern: DisplayRepresentation] = [
        .bars: "Bars", .block: "Block", .half: "Half", .split: "Split", .diagonal: "Diagonal",
        .stripe: "Stripe", .chevron: "Chevron", .corners: "Corners", .frame: "Frame"]
}

enum WDot: String, AppEnum {
    case cream, white, red, blue, yellow, green, orange
    static var typeDisplayRepresentation: TypeDisplayRepresentation = "Dot colour"
    static var caseDisplayRepresentations: [WDot: DisplayRepresentation] = [
        .cream: "Cream", .white: "White", .red: "Red", .blue: "Blue", .yellow: "Yellow", .green: "Green", .orange: "Orange"]
    var rgb: (Double, Double, Double) {
        switch self {
        case .cream: return (246, 236, 214)
        case .white: return (244, 244, 240)
        case .red: return (255, 59, 48)
        case .blue: return (74, 168, 255)
        case .yellow: return (255, 209, 59)
        case .green: return (61, 255, 122)
        case .orange: return (255, 150, 60)
        }
    }
}

enum WLayout: String, AppEnum {
    case two, wide
    static var typeDisplayRepresentation: TypeDisplayRepresentation = "Layout"
    static var caseDisplayRepresentations: [WLayout: DisplayRepresentation] = [.two: "Two (left + right)", .wide: "Wide (one)"]
}

enum WModule: String, AppEnum {
    case clock, calendar, golden, sun, photo
    static var typeDisplayRepresentation: TypeDisplayRepresentation = "Module"
    static var caseDisplayRepresentations: [WModule: DisplayRepresentation] = [
        .clock: "Clock (two zones)", .calendar: "Calendar", .golden: "Golden hour", .sun: "Sun", .photo: "Photo"]
}

enum WWide: String, AppEnum {
    case sunWide, photoInfo
    static var typeDisplayRepresentation: TypeDisplayRepresentation = "Wide module"
    static var caseDisplayRepresentations: [WWide: DisplayRepresentation] = [.sunWide: "Sun (whole day)", .photoInfo: "Photo + details"]
}

enum WBase: String, AppEnum {
    case earth, photo
    static var typeDisplayRepresentation: TypeDisplayRepresentation = "Large widget"
    static var caseDisplayRepresentations: [WBase: DisplayRepresentation] = [.earth: "Earth below, your pick above", .photo: "Photo in the OSMK frame"]
}

enum WHands: String, AppEnum {
    case hands, digital
    static var typeDisplayRepresentation: TypeDisplayRepresentation = "Clock face"
    static var caseDisplayRepresentations: [WHands: DisplayRepresentation] = [.hands: "Hands", .digital: "Digital"]
}

enum WZone: String, AppEnum {
    case local, bangkok, tokyo, seoul, shanghai, hongKong, taipei, singapore, hoChiMinh, jakarta, manila, delhi, dubai, moscow,
         london, paris, berlin, newYork, chicago, losAngeles, honolulu, sydney, auckland, utc
    static var typeDisplayRepresentation: TypeDisplayRepresentation = "Time zone"
    static var caseDisplayRepresentations: [WZone: DisplayRepresentation] = [
        .local: "This iPhone", .bangkok: "Bangkok", .tokyo: "Tokyo", .seoul: "Seoul", .shanghai: "Shanghai", .hongKong: "Hong Kong",
        .taipei: "Taipei", .singapore: "Singapore", .hoChiMinh: "Ho Chi Minh City", .jakarta: "Jakarta", .manila: "Manila",
        .delhi: "Delhi", .dubai: "Dubai", .moscow: "Moscow", .london: "London", .paris: "Paris", .berlin: "Berlin",
        .newYork: "New York", .chicago: "Chicago", .losAngeles: "Los Angeles", .honolulu: "Honolulu", .sydney: "Sydney",
        .auckland: "Auckland", .utc: "UTC"]
    private static let table: [WZone: (String, String)] = [
        .bangkok: ("Asia/Bangkok", "BKK"), .tokyo: ("Asia/Tokyo", "TYO"), .seoul: ("Asia/Seoul", "SEL"), .shanghai: ("Asia/Shanghai", "SHA"),
        .hongKong: ("Asia/Hong_Kong", "HKG"), .taipei: ("Asia/Taipei", "TPE"), .singapore: ("Asia/Singapore", "SIN"),
        .hoChiMinh: ("Asia/Ho_Chi_Minh", "SGN"), .jakarta: ("Asia/Jakarta", "JKT"), .manila: ("Asia/Manila", "MNL"),
        .delhi: ("Asia/Kolkata", "DEL"), .dubai: ("Asia/Dubai", "DXB"), .moscow: ("Europe/Moscow", "MOW"), .london: ("Europe/London", "LON"),
        .paris: ("Europe/Paris", "PAR"), .berlin: ("Europe/Berlin", "BER"), .newYork: ("America/New_York", "NYC"),
        .chicago: ("America/Chicago", "CHI"), .losAngeles: ("America/Los_Angeles", "LAX"), .honolulu: ("Pacific/Honolulu", "HNL"),
        .sydney: ("Australia/Sydney", "SYD"), .auckland: ("Pacific/Auckland", "AKL"), .utc: ("UTC", "UTC")]
    var zone: TimeZone { self == .local ? .current : (TimeZone(identifier: Self.table[self]?.0 ?? "UTC") ?? .current) }
    var code: String { Self.table[self]?.1 ?? "LOC" }
}

enum WFlip: String, AppEnum {
    case normal, mirror, swap, both
    static var typeDisplayRepresentation: TypeDisplayRepresentation = "Colour sides"
    static var caseDisplayRepresentations: [WFlip: DisplayRepresentation] = [
        .normal: "As drawn", .mirror: "Mirrored (left ↔ right)", .swap: "Colours swapped", .both: "Mirrored + swapped"]
}

struct OSMKConfig: WidgetConfigurationIntent {
    static var title: LocalizedStringResource = "OSUMIKA"
    static var description = IntentDescription("Dot-matrix clock, sun, calendar and photo in a moulded shell.")

    @Parameter(title: "Shell colour", default: .black) var shell: WShell
    @Parameter(title: "Shape", default: .mecha) var shape: WShape
    @Parameter(title: "Colour pattern", default: .bars) var pattern: WPattern
    @Parameter(title: "Colour sides", default: .normal) var flip: WFlip
    @Parameter(title: "Dots", default: .cream) var main: WDot
    @Parameter(title: "Accent dots", default: .orange) var accent: WDot
    @Parameter(title: "Large widget", default: .earth) var base: WBase
    @Parameter(title: "Layout", default: .two) var layout: WLayout
    @Parameter(title: "Left (or only)", default: .clock) var left: WModule
    @Parameter(title: "Right", default: .golden) var right: WModule
    @Parameter(title: "Wide", default: .sunWide) var wide: WWide
    @Parameter(title: "Clock face", default: .hands) var face: WHands
    @Parameter(title: "First time zone (white)", default: .local) var homeZone: WZone
    @Parameter(title: "Second time zone", default: .tokyo) var zone: WZone
}
