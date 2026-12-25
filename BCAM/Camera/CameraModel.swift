import AVFoundation
import CoreLocation
import CoreImage
import Photos
import UIKit
import WidgetKit

struct LensOption {
    let label: String
    let device: AVCaptureDevice
    /// raw videoZoomFactor for this preset on `device` (nil = leave as is)
    let zoom: CGFloat?
    /// raw factor that means "1X" on `device` (2.0 on the triple camera, where 1.0 is the ultra wide)
    let base: CGFloat
}

struct ShotJob {
    let look: Look
    let ratio: (Int, Int)
    let heif: Bool
    let wm: WatermarkStyle
    let keepOriginal: Bool
    var number: Int
    let fx: Int
    var lens: String? = nil
    var focal = 0
    var circle: Int? = nil          // round picture: 0 black · 1 white · 2 transparent
    var stereo = false
    var angle: CGFloat = 0
    var focus = CGPoint(x: 0.5, y: 0.5)
    var swap = false
    var cam = false                 // 3DCAM
    var mist = 0
    var trio = false                // three lenses, one photo each
    var place: CLLocation? = nil    // only with GPS switched on and allowed
    var raw = 0                     // 0 none · 1 RAW (Bayer DNG) · 2 Apple ProRAW — kept next to the HEIF in one Photos item
    var rawOnly = false             // FILE › RAW / PRORAW: the DNG alone
    var hdr = false                 // keep the camera's HDR gain map, so bright parts shine on HDR screens
}

final class CameraModel: NSObject, ObservableObject {
    // MARK: option tables
    static let modes = ["MODE", "EV", "SHUTTER", "ISO", "WB", "LOOK", "FX", "FLASH", "RATIO", "FILE", "MP", "GRID", "LENS", "ZOOM", "FLIP", "SOUND", "WMARK", "KEEP", "VRES", "FPS", "FAVONLY"]
    /// Setting: eight groups and ABOUT, never more than nine tiles in one.
    static let settingsGroups: [(name: String, hint: String, tiles: [String])] = [
        ("SHOOT", "EXPOSURE · LENS", ["MODE", "EV", "SHUTTER", "ISO", "WB", "ZOOM", "LENS", "FLASH", "TIMER"]),
        ("LOOK", "LUT · EFFECT · FILTER", ["LOOK", "FX", "MIST", "GRAIN", "GRAINAMT", "FAVONLY", "LUTTURN", "LUT+"]),
        ("FRAME", "SHAPE · GRID", ["RATIO", "CIRCLEBG", "GRID", "FLIP"]),
        ("FILE", "RAW · HDR · MARK · GPS", ["FILE", "HDR", "MP", "WMARK", "WMTHEME", "KEEP", "GPS", "GALLERY", "BACKUP", "HINATA"]),
        ("VIDEO", "SIZE · SPEED", ["VRES", "FPS"]),
        ("3D", "3DCAM · SPATIAL", ["3DVIEWS", "3DSPEED", "3DOUT", "3DDEPTH", "3DSWAP", "3DIMPORT"]),
        ("GRIP", "KNOBS · KEYS · FN", ["GRIP", "LEARN", "SLIDER", "FNSTRIP", "FNDIAL", "QUICK", "PILL"]),
        ("STYLE", "BODY · DOTS · SOUND", ["UI", "BODY", "DOTS", "NAME", "SHUTFX", "SOUND"]),
        ("ABOUT", "ACCESS · RESET · WIDGET", ["ABOUT", "PERMS", "RESET", "WIDGET"])]
    static var version: String { (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String) ?? "" }
    static let tileTitles = ["HINATA": "HINATA", "EV": "EXPOSURE", "WB": "WHITE BAL", "LOOK": "LOOK / LUT", "WMARK": "WATERMARK", "WMTHEME": "MARK THEME", "KEEP": "KEEP ORIGINAL",
                             "LUT+": "IMPORT LUT", "GRIP": "GRIP", "GALLERY": "GALLERY", "FAVONLY": "LUT LIST", "VRES": "VIDEO RES", "FPS": "VIDEO FPS", "FX": "EFFECT", "MODE": "MODE", "NAME": "LED NAME", "PILL": "— KEY", "BODY": "BODY", "DOTS": "DOT COLOUR", "SLIDER": "SCROLL STRIP", "UI": "UI MODE", "SHUTFX": "SHUTTER FX", "TIMER": "SELF-TIMER", "QUICK": "QUICK MENU", "MIST": "FILTER", "HDR": "HDR PHOTO", "LUTTURN": "LUT DIAL", "FNDIAL": "FN + DIAL", "FNSTRIP": "FN + STRIP", "GRAIN": "FILM GRAIN", "GRAINAMT": "GRAIN AMOUNT", "3DVIEWS": "3DCAM VIEWS", "3DDEPTH": "3D TILT", "3DSPEED": "3DCAM SPEED", "3DOUT": "3DCAM FILE", "3DIMPORT": "IMPORT 3D", "3DSWAP": "3D EYES", "CIRCLEBG": "CIRCLE EDGE", "LEARN": "ANOTHER GRIP", "LENSTEST": "LENS TEST", "BACKUP": "OSMK BACKUP", "ABOUT": "VERSION", "PERMS": "PERMISSIONS", "WIDGET": "WIDGET", "GPS": "GPS IN PHOTOS"]
    static let tileHints = ["HINATA": "SUN · MAP · AR ›", "EV": "RING", "SHUTTER": "LEFT KNOB", "ISO": "RIGHT KNOB", "LOOK": "ALL LUTS", "GRIP": "WHAT EACH KNOB DOES ›", "LEARN": "CHOOSE · TEACH ›", "LENSTEST": "WHAT THIS PHONE CAN DO ›", "BACKUP": "WI-FI → BEWARE SAFELIGHT PC ›",
                            "LUT+": ".CUBE · .PNG", "GALLERY": "PHOTOS ›", "WMARK": "WATERMARK", "WMTHEME": "STEEL MATERIAL", "KEEP": "SAVE CLEAN COPY", "FAVONLY": "★ ONLY", "FLASH": "LED / SCREEN", "RESET": "EXPOSURE · LOOK · FRAME", "MODE": "PHOTO · VIDEO · 3D · TRIO", "NAME": "BOTTOM BAR", "PILL": "KEY FACE", "BODY": "METAL · CAMERA · LEATHER", "DOTS": "ALL DISPLAYS", "SLIDER": "STRIP CONTROLS", "ABOUT": "LENS · SENSOR", "UI": "CAMERA / PHONE", "SHUTFX": "PHONE KEY", "TIMER": "OFF · 3S · 10S", "FX": "VHS · COMPACT · 8BIT · FILM", "GRAIN": "SIZE FOR FX FILM", "HDR": "BRIGHT HIGHLIGHTS · HEIF", "LUTTURN": "TURN: ALL / ★ ONLY", "FNDIAL": "DIAL WITH FN ON", "FNSTRIP": "STRIP WITH FN ON", "GRAINAMT": "HOW MUCH FOR FX FILM", "QUICK": "CHOOSE ITEMS", "3DDEPTH": "HOW FAR IT MOVES", "3DSPEED": "LOOP", "3DVIEWS": "2 = REAL PHOTOS ONLY", "MIST": "MIST · CHROMIUM", "3DOUT": "VIDEO / GIF", "3DIMPORT": "IPHONE SPATIAL PHOTO", "3DSWAP": "IF DEPTH LOOKS INSIDE OUT", "CIRCLEBG": "RATIO › CIRCLE", "PERMS": "WHAT IOS ALLOWS ›", "WIDGET": "PHOTO · GALLERY · BEWARE ›", "GPS": "PHOTOS MAP", "RATIO": "SHAPE"]
    static let evValues: [Float] = (-9...9).map { Float((Double($0) / 3.0 * 10).rounded() / 10) }
    static let wbValues = [0] + Array(stride(from: 2300, through: 10000, by: 100))
    static let ratios: [(Int, Int)] = [(16, 9), (4, 3), (3, 2), (1, 1), (21, 9), (5, 4), (16, 10), (185, 100), (239, 100), (143, 100), (3, 4), (9, 16), (1, 1)]
    static let ratioNames = ["16:9", "4:3", "3:2", "1:1", "21:9", "5:4", "16:10", "1.85:1", "2.39:1", "1.43:1", "3:4", "9:16", "CIRCLE"]
    var isCircle: Bool { ratioIdx == Self.ratios.count - 1 }
    static let files = ["HEIF", "JPEG", "RAW+HEIF", "PRORAW+HEIF", "RAW", "PRORAW"]
    static let grids = ["OFF", "3×3", "PHI", "SPIRAL", "SPIRAL R", "DIAG", "CROSS", "4×4"]
    static let isoStops = [25, 32, 40, 50, 64, 80, 100, 125, 160, 200, 250, 320, 400, 500, 640, 800,
                           1000, 1250, 1600, 2000, 2500, 3200, 4000, 5000, 6400, 8000, 10000,
                           12800, 16000, 20000, 25600]
    static let shutterStops: [Double] = [8000, 6400, 5000, 4000, 3200, 2500, 2000, 1600, 1250, 1000, 800, 640, 500, 400, 320,
                                         250, 200, 160, 125, 100, 80, 60, 50, 40, 30, 25, 20, 15, 13, 10, 8, 6, 5, 4,
                                         3, 2.5, 2, 1.6, 1.3, 1].map { 1.0 / $0 }

    // MARK: published state
    @Published var mode = 0
    @Published var evIdx = 9
    @Published var shIdx = 0          // 0 = AUTO
    @Published var isoIdx = 0         // 0 = AUTO
    @Published var wbIdx = 0
    @Published var lookIdx = 1
    @Published var ratioIdx = 0 { didSet { updateRenderRatio() } }
    @Published var fileIdx = 0
    @Published var mpIdx = 0
    var virtualMaxMP = 0
    var virtualWB = false           // the multi-lens camera accepts manual white balance (checked when it opens)
    var mpWant = 24                 // wanted MP (12/24/48)
    /// Lens case: a mounted "lens" limits the zoom to its range (nil = free zoom). Favourites (★) are swiped through.
    @Published var lensName: String? = UserDefaults.standard.string(forKey: "bcam.lensCase") {
        didSet { UserDefaults.standard.set(lensName, forKey: "bcam.lensCase") } }
    @Published var favLenses: Set<String> = Set(UserDefaults.standard.stringArray(forKey: "bcam.favLenses") ?? ["28", "35", "70-200"]) {
        didSet { UserDefaults.standard.set(Array(favLenses), forKey: "bcam.favLenses") } }
    @Published var lensCaseOpen = false
    /// Quick menu: which settings it lists (chosen in Setting › QUICK MENU), and the row the dial is on.
    @Published var quickItems: [String] = UserDefaults.standard.stringArray(forKey: "bcam.quick") ?? CameraModel.quickDefault {
        didSet { UserDefaults.standard.set(quickItems, forKey: "bcam.quick") } }
    @Published var quickSel = 0
    @Published var quickAnimAt: Date? = nil         // glitch on the setting key after it was swiped
    var resting = false                             // main: session stopped because Setting / Gallery covers the picture
    var restPending = false
    /// Manual exposure values as real numbers (not list positions), so a lens with a different list keeps the same value.
    var expSnap: (sh: Double?, iso: Float?, ev: Float, wb: Int) = (nil, nil, 0, 0)
    @Published var galleryZoom: CGFloat = 1
    @Published var gridIdx = 1
    @Published var lensIdx = 0
    @Published var shots = 0
    @Published var menuOpen = false
    @Published var showPlayback = false
    /// Fast-changing readouts live outside @Published so they don't rebuild the whole screen 10× a second;
    /// the panels that show them redraw on their own timeline.
    var hist: [Float] { get { LiveData.shared.hist } set { LiveData.shared.hist = newValue } }
    @Published var lastPhoto: UIImage?
    @Published var captureAngle: CGFloat = 0 { didSet { updateRenderRatio() } }
    @Published var looks: [Look] = [Look.standard] { didSet { ccLookNames = looks.map { $0.name }; refreshControls() } }
    var ccLookNames: [String] = ["STD"]                  // copy for sessionQ
    @Published var isoValues: [Int] = []
    @Published var shValues: [Double] = []
    @Published var mpValues: [CMVideoDimensions] = []
    @Published var lenses: [LensOption] = []
    var liveISO: Float { get { LiveData.shared.iso } set { LiveData.shared.iso = newValue } }
    var liveShutter: Double { get { LiveData.shared.shutter } set { LiveData.shared.shutter = newValue } }
    @Published var aperture: Float = 0
    var meterOffset: Float { get { LiveData.shared.meter } set { LiveData.shared.meter = newValue } }
    @Published var flashTick = 0
    @Published var afTarget: CGPoint?     // normalised in the visible picture
    @Published var afStamp = Date.distantPast
    @Published var authorized = true
    @Published var gripSetupOpen = false { didSet { if !gripSetupOpen, lesson != nil { lesson = nil }; if gripSetupOpen != oldValue { restCheck() } } }
    @Published var grip = GripProfile.retro             // the knobs of the grip in use
    var gripAll: [String: GripProfile] = [:], gripID = RetroBar.builtIn
    weak var gripLink: RetroBar?
    @Published var lesson: GripLesson?                  // LEARN GRIP is listening
    @Published var gripSel = 0
    @Published var gripLit: Int?                        // just moved (for the page)
    var gripLitAt = Date.distantPast
    var gripTurns: [Int: Int] = [:]
    var gripKnob = 0
    @Published var zoom: CGFloat = 1          // raw videoZoomFactor
    @Published var zoomBase: CGFloat = 1      // raw factor shown as 1X
    var zoomDisplay: String { Self.zoomLabel(zoom / max(zoomBase, 0.01)) }
    @Published var flipFront = true      // mirror the front camera (preview + saved photo)
    @Published var optionMode: String? { didSet { if oldValue == "MYGRIP", optionMode != "MYGRIP" { gripLink?.look(false) } } }
    @Published var optionSel = 0
    @Published var favLooks = Set<String>()
    @Published var favOnly = false
    @Published var fxIdx = 0
    @Published var flashIdx = 0
    @Published var videoMode = false
    @Published var stereoMode = false
    @Published var stereoCam = false
    @Published var stereoViews = UserDefaults.standard.integer(forKey: "bcam.3dViews") { didSet { UserDefaults.standard.set(stereoViews, forKey: "bcam.3dViews") } }
    @Published var mistIdx = max(0, min(Mist.names.count - 1, UserDefaults.standard.integer(forKey: "bcam.mist"))) { didSet { UserDefaults.standard.set(mistIdx, forKey: "bcam.mist") } }
    var mistLevel = 0                                   // videoQ
    var stereoDevice: AVCaptureDevice?
    @Published var trioMode = false
    @Published var trioBig = UserDefaults.standard.bool(forKey: "bcam.trioBig")      // 48MP one by one instead of 12MP at once
    @Published var trioBusy = false                                 // the 48MP photos are being taken
    var trioDevice: AVCaptureDevice?
    var trioPairOn = false, trioRun: TrioRun?, trioGot: [Int64: Int] = [:]           // sessionQ only
    var stereoZoomBack: CGFloat = 2
    var stereoParts: [Int64: [(Data, Bool)]] = [:]      // sessionQ only: (photo, from the ultra wide?)
    var exporting = false
    let viewQ = DispatchQueue(label: "bcam.stereo", qos: .userInitiated)
    @Published var stereoDepth = UserDefaults.standard.object(forKey: "bcam.3dDepth") as? Int ?? 1 { didSet { UserDefaults.standard.set(stereoDepth, forKey: "bcam.3dDepth") } }
    @Published var stereoSpeed = UserDefaults.standard.object(forKey: "bcam.3dSpeed") as? Int ?? 1 { didSet { UserDefaults.standard.set(stereoSpeed, forKey: "bcam.3dSpeed") } }
    @Published var stereoOut = UserDefaults.standard.integer(forKey: "bcam.3dOut") { didSet { UserDefaults.standard.set(stereoOut, forKey: "bcam.3dOut") } }
    @Published var stereoSwap = UserDefaults.standard.bool(forKey: "bcam.3dSwap") { didSet { UserDefaults.standard.set(stereoSwap, forKey: "bcam.3dSwap") } }
    @Published var circleBG = UserDefaults.standard.integer(forKey: "bcam.circleBG") { didSet { UserDefaults.standard.set(circleBG, forKey: "bcam.circleBG") } }
    @Published var vresIdx = 0
    @Published var fpsIdx = 1
    @Published var isRecording = false { didSet { Sounds.shared.recording = isRecording; restCheck() } }
    @Published var uiMode = UserDefaults.standard.string(forKey: "bcam.ui") ?? "CAMERA" {
        didSet { UserDefaults.standard.set(uiMode, forKey: "bcam.ui"); if uiMode != "PHONE" { phonePortrait = false }; applyOrientation(); applyPhoneAngle() } }
    /// PHONE mode held upright → preview frames are turned to portrait (set by PhoneScreen from its size).
    var phonePortrait = false { didSet { if oldValue != phonePortrait { applyPhoneAngle() } } }
    var connAngle: CGFloat = 0                         // rotation applied to the preview frames (90 in PHONE portrait)
    @Published var phoneTab = 0
    @Published var afLocked = false
    @Published var timerSecs = UserDefaults.standard.integer(forKey: "bcam.timer") {
        didSet { UserDefaults.standard.set(timerSecs, forKey: "bcam.timer") } }
    @Published var countdownEnd: Date? = nil
    @Published var shutFx = UserDefaults.standard.object(forKey: "bcam.shutfx") as? Int ?? 1 {
        didSet { UserDefaults.standard.set(shutFx, forKey: "bcam.shutfx") } }
    var shotAt = Date.distantPast
    @Published var skinTick = 0                         // bump to redraw everything after a skin change
    @Published var stripTarget = UserDefaults.standard.string(forKey: "bcam.strip") ?? "ZOOM" {
        didSet { UserDefaults.standard.set(stripTarget, forKey: "bcam.strip") } }
    var stripUntil = Date.distantPast
    var stripShown = "ZOOM"                                      // what the strip changed last (FN can send it elsewhere)
    @Published var modeAnimAt: Date? = nil          // ● key: PHOTO blink / VIDEO run animation
    @Published var ledName = { let s = UserDefaults.standard.string(forKey: "bcam.ledName") ?? "ホ゛ストン"; return s == "B•CAM" ? "OSMK" : s }() {
        didSet { UserDefaults.standard.set(ledName, forKey: "bcam.ledName") } }
    @Published var pillStyle = UserDefaults.standard.integer(forKey: "bcam.pillStyle") {
        didSet { UserDefaults.standard.set(pillStyle, forKey: "bcam.pillStyle") } }
    @Published var pillText = UserDefaults.standard.string(forKey: "bcam.pillText") ?? "BOSTON" {
        didSet { UserDefaults.standard.set(pillText, forKey: "bcam.pillText") } }
    @Published var promptKind: String? = nil
    @Published var promptText = ""
    @Published var screenFlashOn = false
    var recStart = Date()
    var savedBrightness: CGFloat = -1
    let audioOut = AVCaptureAudioDataOutput()
    var audioInput: AVCaptureDeviceInput?
    var assetWriter: AVAssetWriter?
    var videoInput: AVAssetWriterInput?
    var audioWriterInput: AVAssetWriterInput?
    var pixelAdaptor: AVAssetWriterInputPixelBufferAdaptor?
    var writerURL: URL?
    var writerState = 0           // videoQ: 0 idle, 1 start on next frame, 2 writing, 3 finishing
    var recordAngle: CGFloat = 0
    var recordRatio: CGFloat = 16.0 / 9.0       // videoQ: shape of the recording (landscape frame)
    var recordCircle: Int? = nil                // videoQ
    var fxLevel = 0               // videoQ
    @Published var wmStyle = 0           // WatermarkStyle raw
    @Published var keepOriginal = true
    @Published var hdrOn = UserDefaults.standard.object(forKey: "bcam.hdr") == nil ? true : UserDefaults.standard.bool(forKey: "bcam.hdr") { didSet { UserDefaults.standard.set(hdrOn, forKey: "bcam.hdr") } }
    @Published var favTurn = UserDefaults.standard.bool(forKey: "bcam.favTurn") { didSet { UserDefaults.standard.set(favTurn, forKey: "bcam.favTurn") } }
    @Published var fnDial = UserDefaults.standard.string(forKey: "bcam.fnDial") ?? "OFF" { didSet { UserDefaults.standard.set(fnDial, forKey: "bcam.fnDial") } }
    @Published var fnStrip = UserDefaults.standard.string(forKey: "bcam.fnStrip") ?? "OFF" { didSet { UserDefaults.standard.set(fnStrip, forKey: "bcam.fnStrip") } }
    @Published var galleryOpen = false { didSet { restCheck() } }
    @Published var galleryFull = false
    @Published var edit: EditModel? { didSet { restCheck() } }      // SAFELIGHT page; the camera is off while it is open
    @Published var restOn = false { didSet { if restOn != oldValue { restCheck() } } }       // REST: the camera is off …
    @Published var restShown = false                                // … and the case is on the screen (also while it opens)
    @Published var restLeaving = false
    @Published var restClosed = false                               // nothing of the camera page is visible
    @Published var hot = false                                      // iOS: the phone is getting too warm
    @Published var export: ExportJob?                               // EXPORT page
    @Published var testOpen = false                                 // ABOUT › LENS TEST
    @Published var hinataOpen = false {                              // HINATA (sun · map · AR) inside the viewfinder: the camera rests except in AR
        didSet {
            if hinataOpen, !oldValue { settingsOpen = false; menuOpen = false; galleryOpen = false; optionMode = nil }
            if !hinataOpen { hinataAR = false }
            restCheck()
        }
    }
    @Published var hinataAR = false { didSet { restCheck() } }      // SHŌJUN draws over the live viewfinder
    @Published var backupOpen = false                               // FILE › OSMK BACKUP (camera stays off)
    @Published var permsOpen = false                                // what iOS allows
    @Published var widgetOpen = false                               // ABOUT › WIDGET: the photo on the widgets
    @Published var selecting = false { didSet { if !selecting { picked = [] } } }
    @Published var picked = Set<String>()
    var editable: [String: Bool] = [:]                              // main: still photo? (by asset id)
    @Published var gallerySel = 0
    @Published var settingsOpen = false { didSet { restCheck() } }
    @Published var settingsPage = 0
    @Published var settingsSel = 0
    @Published var importerOpen = false
    @Published var toast = ""
    /// Camera Control (the side button): iOS's own overlay is showing (its value label sits in our little screen then).
    @Published var ccFull = false
    @Published var ccActive = false
    @Published var ccStep = 1                               // 1 = sliding a value, 2 = iOS's menu open (best guess, see ccTick)
    @Published var ccLog = "CC —"                           // TEMPORARY: signals from iOS, to learn the steps
    var ccEvents: [(String, Date)] = []
    var ccPickAt = Date.distantPast
    var ccInUse: Bool { ccActive || ccFull }
    let ccDelegate = OSMKControlsDelegate()
    var ccPickers: [String: AVCaptureIndexPicker] = [:]     // sessionQ builds, main sets selectedIndex
    var ccTitles: [String: [String]] = [:]                  // sessionQ
    /// METER in the notch: last reading (not applied until a double tap).
    @Published var meterRead: MeterReading? = nil
    var meterTapAt = Date.distantPast
    /// Shortcut layer shown on the grip page: turn · FN + turn · half press + turn
    @Published var gripSetupLayer = 0
    var centerHeld = false
    @Published var fnLatched = false
    var fnHeld: Bool { fnLatched }
    var fnDownAt = Date.distantPast
    var menuKeyHeld = false
    var menuKeyUsed = false
    var centerDownAt = Date.distantPast
    var centerConsumed = false
    var halfArmedUntil = Date.distantPast
    var resetArmed = Date.distantPast, resetAt = Date.distantPast

    static let gripTargets = ["SHUTTER", "ISO", "EV", "WB", "LOOK", "RATIO", "LENS", "ZOOM", "GRID", "DIAL", "OFF"]
    var focusBeepAt: Date?
    var lastBackIdx = 0

    let renderer = PreviewRenderer()
    let session = AVCaptureSession()

    let sessionQ = DispatchQueue(label: "bcam.session")
    let videoQ = DispatchQueue(label: "bcam.video")
    let processQ = DispatchQueue(label: "bcam.process", qos: .userInitiated)
    let photoOut = AVCapturePhotoOutput()
    let videoOut = AVCaptureVideoDataOutput()
    var device: AVCaptureDevice?
    /// main: the camera we've already asked the session to switch to (the switch itself runs later on sessionQ).
    var routeDevice: AVCaptureDevice?
    var activeDevice: AVCaptureDevice? { routeDevice ?? device }
    var coordinator: AVCaptureDevice.RotationCoordinator?
    var angleObs: NSKeyValueObservation?
    var previewAngleObs: NSKeyValueObservation?
    /// Physical back lenses of the virtual camera, with the virtual zoom factor where each one takes over.
    var backPhysical: [(dev: AVCaptureDevice, start: CGFloat)] = []
    /// Apple's virtual (multi-lens) camera can't do manual shutter/ISO/WB, so manual settings run on the physical lens.
    var manualActive: Bool { shIdx > 0 || isoIdx > 0 || wbIdx > 0 }
    /// AUTO always stays on the multi-lens camera (smooth zoom, iOS picks the lens).
    /// Only manual SPEED / ISO (and WB when the multi-lens camera can't take it) lock a physical lens.
    var routePhysical: Bool { shIdx > 0 || isoIdx > 0 || (wbIdx > 0 && !virtualWB) }
    var previewFilter: CIFilter?        // videoQ only
    var frameCount = 0                  // videoQ only
    var lastShot: CFTimeInterval = 0
    var jobs: [Int64: ShotJob] = [:]    // sessionQ only
    var rawParts: [Int64: (raw: Data?, main: Data?)] = [:]   // sessionQ only: RAW + HEIF of one press, until both are in
    var poll: Timer?
    var frameAspect: CGFloat = 4.0 / 3.0
    let ciContext = CIContext(options: [.cacheIntermediates: false])
    let store = UserDefaults.standard
    var started = false

    override init() {
        super.init()
        load()
    }

    var portrait: Bool { captureAngle.isFinite && Int(captureAngle.rounded()) % 180 != 0 }
    var currentMode: String { Self.modes[mode] }

    // MARK: lifecycle
    func start() {
        guard !started else { return }
        started = true
        AVCaptureDevice.requestAccess(for: .video) { ok in                // answered on PermissionPage already, no question appears
            DispatchQueue.main.async { self.authorized = ok }
            guard ok else { return }
            self.sessionQ.async { self.setup() }
        }
        PHPhotoLibrary.requestAuthorization(for: .readWrite) { _ in DispatchQueue.main.async { GalleryStore.shared.prune() } }
        Locator.shared.sync(!cameraResting)
        reloadLooks()
        poll = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] _ in self?.pollDevice() }
        NotificationCenter.default.addObserver(self, selector: #selector(subjectChanged),
                                               name: AVCaptureDevice.subjectAreaDidChangeNotification, object: nil)
    }

    static func zoomLabel(_ x: CGFloat) -> String {
        if abs(x - x.rounded()) < 0.05 { return "\(Int(x.rounded()))X" }
        return String(format: "%.1fX", Double(x))
    }

    /// Back lenses are presets on ONE virtual device (ultra wide + wide + tele), so switching
    /// between them is just a zoom ramp – iOS hands over between the physical lenses seamlessly.
    static func discoverLenses() -> [LensOption] {
        var out: [LensOption] = []
        if let b = AVCaptureDevice.default(.builtInTripleCamera, for: .video, position: .back)
            ?? AVCaptureDevice.default(.builtInDualWideCamera, for: .video, position: .back)
            ?? AVCaptureDevice.default(.builtInDualCamera, for: .video, position: .back)
            ?? AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back) {
            let sw = b.virtualDeviceSwitchOverVideoZoomFactors.map { CGFloat(truncating: $0) }
            let types = b.constituentDevices.map { $0.deviceType }
            let hasUltra = types.contains(.builtInUltraWideCamera)
            let hasTele = types.contains(.builtInTelephotoCamera)
            let base: CGFloat = hasUltra ? (sw.first ?? 2) : 1
            var shown: [CGFloat] = hasUltra ? [0.5, 1, 2] : [1, 2]
            if hasTele, let t = sw.last {
                let tele = t / base
                shown += [tele, tele * 2]
            }
            var seen = Set<Int>()
            for x in shown.sorted() where !seen.contains(Int(x * 10)) {
                seen.insert(Int(x * 10))
                out.append(LensOption(label: zoomLabel(x), device: b, zoom: x * base, base: base))
            }
        }
        // iPhone 17 square-sensor "Center Stage" front camera is exposed as the front ultra wide.
        if let d = AVCaptureDevice.default(.builtInUltraWideCamera, for: .video, position: .front)
            ?? AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .front) {
            out.append(LensOption(label: "FRONT", device: d, zoom: 1, base: 1))
        }
        return out
    }

    /// Switch preset. Same device → smooth ramp; other device (front/back) → reconfigure.
    func selectLens(_ i: Int) {
        guard lenses.indices.contains(i) else { return }
        if stereoMode { say("3D • 24MM ONLY"); return }
        if trioMode { say("TRIO • ALL 3 LENSES"); return }
        let o = lenses[i]
        lensIdx = i
        zoomBase = o.base
        zoom = o.zoom ?? zoom
        applyRoute(animated: true)
        save()
    }

    /// Which real device + zoom factor to use for the current lens/zoom and manual state.
    func resolveRoute() -> (AVCaptureDevice, CGFloat)? {
        if stereoMode, let d = stereoDevice {
            return (d, d.virtualDeviceSwitchOverVideoZoomFactors.first.map { CGFloat(truncating: $0) } ?? 2)     // where the main lens takes over
        }
        if trioMode, let r = trioRoute() { return r }
        guard lenses.indices.contains(lensIdx) else { return nil }
        let o = lenses[lensIdx]
        if o.device.position == .front || !routePhysical || backPhysical.isEmpty { return (o.device, zoom) }
        var i = backPhysical.lastIndex(where: { zoom >= $0.start - 0.001 }) ?? 0
        // hysteresis: going up, stay on the lens in use until 8 % past the hand-over (no flicker at the edge)
        if let cur = backPhysical.firstIndex(where: { $0.dev === activeDevice }), cur < i, zoom < backPhysical[i].start * 1.08 { i = cur }
        let p = backPhysical[i]
        return (p.dev, zoom / p.start)
    }

    func applyRoute(animated: Bool, rate: Float = 7) {
        guard let route = resolveRoute() else { return }
        let d = route.0, z = route.1
        // Compare with the camera already requested, not the one still running: while a switch is queued every
        // finger move used to queue another full switch (dozens in a row → long stutter).
        let same = activeDevice === d
        if !same { routeDevice = d; renderer.beginHop() }
        sessionQ.async {
            if self.trioRun != nil { return }                        // the 48MP photos come first, the route is set again after them
            if self.device !== d || self.trioPairOn != (self.trioMode && !self.trioBig) { self.configure(d) }
            guard let cur = self.device, (try? cur.lockForConfiguration()) != nil else { return }
            defer { cur.unlockForConfiguration() }
            let v = max(cur.minAvailableVideoZoomFactor, min(cur.maxAvailableVideoZoomFactor, z))
            if same && animated { cur.ramp(toVideoZoomFactor: v, withRate: rate) } else { cur.cancelVideoZoomRamp(); cur.videoZoomFactor = v }
        }
    }

    /// Call after changing shutter / ISO / WB: hops between virtual and physical camera when needed.
    func manualChanged(from wasManual: Bool, apply: () -> Void) {
        snapExposure()
        if wasManual != manualActive, let route = resolveRoute(), route.0 !== activeDevice {
            applyRoute(animated: false)      // configure() re-applies exposure + WB on the new device
        } else {
            apply()
        }
    }

    func setup() {
        setupControls()
        AVCaptureDevice.centerStageControlMode = .app
        AVCaptureDevice.isCenterStageEnabled = false
        let ls = Self.discoverLenses()
        guard !ls.isEmpty else { return }
        if let b = ls.first(where: { $0.device.position == .back })?.device {
            let sw = b.virtualDeviceSwitchOverVideoZoomFactors.map { CGFloat(truncating: $0) }
            let cons = b.constituentDevices
            let order: [AVCaptureDevice.DeviceType] = [.builtInUltraWideCamera, .builtInWideAngleCamera, .builtInTelephotoCamera]
            let phys = order.compactMap { t in cons.first { $0.deviceType == t } }
            if phys.count >= 2 {
                var list: [(dev: AVCaptureDevice, start: CGFloat)] = []
                for (i, d) in phys.enumerated() {
                    list.append((dev: d, start: i == 0 ? 1 : (sw.indices.contains(i - 1) ? sw[i - 1] : 1)))
                }
                backPhysical = list
            }
        }
        let oneX = ls.firstIndex { $0.label == "1X" } ?? 0
        let idx = (lensIdx >= 0 && lensIdx < ls.count) ? lensIdx : oneX
        let o = ls[idx]
        DispatchQueue.main.async {
            self.lenses = ls; self.lensIdx = idx; self.lastBackIdx = oneX
            self.zoomBase = o.base; self.zoom = o.zoom ?? 1
            self.applyRoute(animated: false)
            if !self.resting { self.sessionQ.async { if !self.session.isRunning { self.session.startRunning() } } }
        }
    }

    /// sessionQ
    func configure(_ dev: AVCaptureDevice) {
        session.beginConfiguration()
        let trioPair = trioMode && !trioBig && dev === trioDevice
        trioPairOn = trioPair
        let pairWanted = stereoMode && dev === stereoDevice || trioPair
        if photoOut.isVirtualDeviceConstituentPhotoDeliveryEnabled && !pairWanted { photoOut.isVirtualDeviceConstituentPhotoDeliveryEnabled = false }
        let preset = presetForMode(dev)
        session.sessionPreset = session.canSetSessionPreset(preset) ? preset : .high
        for i in session.inputs { session.removeInput(i) }
        audioInput = nil
        guard let input = try? AVCaptureDeviceInput(device: dev), session.canAddInput(input) else {
            session.commitConfiguration(); return
        }
        session.addInput(input)
        if !session.outputs.contains(photoOut), session.canAddOutput(photoOut) { session.addOutput(photoOut) }
        if pairWanted { if session.canSetSessionPreset(.photo) { session.sessionPreset = .photo } }
        else if !videoMode { pickHighResPhotoFormat(dev) }
        if !session.outputs.contains(videoOut) {
            videoOut.videoSettings = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA]
            videoOut.alwaysDiscardsLateVideoFrames = true
            videoOut.setSampleBufferDelegate(self, queue: videoQ)
            if session.canAddOutput(videoOut) { session.addOutput(videoOut) }
        }
        let front = dev.position == .front
        if let c = videoOut.connection(with: .video) {
            let a: CGFloat = 0   // landscape-right UI: both cameras need 0° (front at 180° showed upside down)
            if c.isVideoRotationAngleSupported(a) { c.videoRotationAngle = a; connAngle = a }
        }
        // Everything that changes the capture pipeline goes in this ONE configuration block — each change made after
        // commit (photo size, quality, mirroring) used to rebuild the pipeline again, so a lens switch took seconds.
        let fmt = dev.activeFormat
        let dims = Self.uniqueByMP(fmt.supportedMaxPhotoDimensions)
        if let biggest = pairWanted ? (dims.first(where: { Self.mpOf($0) >= 11 }) ?? dims.last) : dims.last, photoOut.connection(with: .video) != nil,
           photoOut.maxPhotoDimensions.width != biggest.width || photoOut.maxPhotoDimensions.height != biggest.height {
            photoOut.maxPhotoDimensions = biggest
        }
        if photoOut.maxPhotoQualityPrioritization != .quality { photoOut.maxPhotoQualityPrioritization = .quality }
        if photoOut.isAppleProRAWSupported, photoOut.isAppleProRAWEnabled != (fileIdx == 3 || fileIdx == 5) { photoOut.isAppleProRAWEnabled = fileIdx == 3 || fileIdx == 5 }
        if pairWanted, photoOut.isVirtualDeviceConstituentPhotoDeliverySupported { photoOut.isVirtualDeviceConstituentPhotoDeliveryEnabled = true }
        applyMirroringLocked(front: front, flip: flipFront)
        applyExposureLocked(dev)        // same exposure + colour on the new lens before its first frame
        applyWBLocked(dev)
        installControlsLocked(dev)
        session.commitConfiguration()
        device = dev

        let d = CMVideoFormatDescriptionGetDimensions(fmt.formatDescription)
        frameAspect = CGFloat(max(d.width, d.height)) / CGFloat(max(1, min(d.width, d.height)))

        DispatchQueue.main.async { self.setupRotation(dev, front: front) }

        var isos = Self.isoStops.filter { Float($0) >= fmt.minISO - 0.5 && Float($0) <= fmt.maxISO + 0.5 }
        let lo = Int(fmt.minISO.rounded()), hi = Int(fmt.maxISO.rounded())
        if isos.first != lo { isos.insert(lo, at: 0) }
        if isos.last != hi { isos.append(hi) }
        let minD = fmt.minExposureDuration.seconds, maxD = fmt.maxExposureDuration.seconds
        let shs = Self.shutterStops.filter { $0 >= minD * 0.99 && $0 <= maxD * 1.01 }
        let ap = dev.lensAperture

        let wbOK = dev.isLockingWhiteBalanceWithCustomDeviceGainsSupported
        DispatchQueue.main.async {
            // keep the chosen VALUE: find it again in this lens's list (lists differ per lens)
            func near<T: BinaryFloatingPoint>(_ v: T, _ l: [T]) -> Int { l.indices.min { abs(log(Double(l[$0]) / Double(v))) < abs(log(Double(l[$1]) / Double(v))) } ?? 0 }
            let sh = self.expSnap.sh, iso = self.expSnap.iso
            self.isoValues = isos
            self.shValues = shs
            self.mpValues = dims
            if let iso { self.isoIdx = 1 + near(Double(iso), isos.map { Double($0) }) } else { self.isoIdx = 0 }
            if let sh { self.shIdx = 1 + near(sh, shs) } else { self.shIdx = 0 }
            if dev.isVirtualDevice && dev.position == .back && !pairWanted {
                self.virtualMaxMP = dims.map { Self.mpOf($0) }.max() ?? 0
                self.virtualWB = wbOK
            }
            let want = self.mpWant
            self.mpIdx = dims.lastIndex(where: { Self.mpOf($0) <= want + 1 }) ?? 0
            self.aperture = ap
            self.updatePreviewLook()
            self.updateRenderRatio()
            self.syncControls()
            if self.videoMode { self.reconfigureForMode() }
        }
    }

    /// main thread: Apple's RotationCoordinator gives the capture angle (photo upright when held vertical)
    /// and, for the front camera, the preview angle that matches our fixed landscape UI.
    func setupRotation(_ dev: AVCaptureDevice, front: Bool) {
        let coord = AVCaptureDevice.RotationCoordinator(device: dev, previewLayer: renderer.anchorLayer.superlayer == nil ? nil : renderer.anchorLayer)
        coordinator = coord
        previewAngleObs = nil
        if front {
            previewAngleObs = coord.observe(\.videoRotationAngleForHorizonLevelPreview, options: [.initial, .new]) { [weak self] c, _ in
                let a = c.videoRotationAngleForHorizonLevelPreview
                guard let self, !self.phonePortrait else { return }
                self.sessionQ.async {
                    guard let conn = self.videoOut.connection(with: .video), conn.isVideoRotationAngleSupported(a) else { return }
                    conn.videoRotationAngle = a
                    self.connAngle = a
                    DispatchQueue.main.async { self.updateRenderRatio() }
                }
            }
        }
        applyPhoneAngle()
        angleObs = coord.observe(\.videoRotationAngleForHorizonLevelCapture, options: [.initial, .new]) { [weak self] c, _ in
            let a = c.videoRotationAngleForHorizonLevelCapture
            DispatchQueue.main.async { self?.captureAngle = a }
        }
    }

    /// The .photo preset on the multi-lens (virtual) camera stops at 24MP. Choose the format that offers
    /// the biggest still (48MP) while keeping a light 4:3 preview stream.
    func pickHighResPhotoFormat(_ dev: AVCaptureDevice) {
        func px(_ d: CMVideoDimensions) -> Int { Int(d.width) * Int(d.height) }
        // any format may carry the 48MP still (not only 4:3 video ones); prefer 4:3, then a light preview
        func four3(_ f: AVCaptureDevice.Format) -> Bool {
            let v = CMVideoFormatDescriptionGetDimensions(f.formatDescription)
            return abs(Double(v.width) / Double(max(1, v.height)) - 4.0 / 3.0) < 0.02
        }
        let candidates = dev.formats.filter { !$0.supportedMaxPhotoDimensions.isEmpty }
        let best = candidates.max { a, b in
            let pa = a.supportedMaxPhotoDimensions.map(px).max() ?? 0
            let pb = b.supportedMaxPhotoDimensions.map(px).max() ?? 0
            if pa != pb { return pa < pb }
            if four3(a) != four3(b) { return !four3(a) }
            // same still size: prefer the preview stream closest to 1920 wide (cheaper to filter live)
            let va = CMVideoFormatDescriptionGetDimensions(a.formatDescription).width
            let vb = CMVideoFormatDescriptionGetDimensions(b.formatDescription).width
            return abs(Int(va) - 1920) > abs(Int(vb) - 1920)
        }
        guard let f = best else { return }
        if dev.activeFormat == f { return }
        guard (try? dev.lockForConfiguration()) != nil else { return }
        dev.activeFormat = f
        dev.unlockForConfiguration()
    }

    static func uniqueByMP(_ dims: [CMVideoDimensions]) -> [CMVideoDimensions] {
        var seen = Set<Int>()
        var out: [CMVideoDimensions] = []
        for d in dims.sorted(by: { Int($0.width) * Int($0.height) < Int($1.width) * Int($1.height) }) {
            let mp = mpOf(d)
            if !seen.contains(mp) { seen.insert(mp); out.append(d) }
        }
        return out
    }

    static func mpOf(_ d: CMVideoDimensions) -> Int { Int((Double(d.width) * Double(d.height) / 1_000_000).rounded()) }

    // MARK: controls
    func step(_ dir: Int) {
        if optionMode != nil {
            let n = optionList(optionMode!).count
            optionSel = max(0, min(n - 1, optionSel + dir))
            return
        }
        if lensCaseOpen { stepLensCase(dir); return }
        if gripSetupOpen { gripStep(dir); return }
        if galleryOpen { galleryMove(dir); return }
        if settingsOpen {
            let n = max(1, settingsTiles.count)
            settingsSel = ((settingsSel + dir) % n + n) % n
            return
        }
        if menuOpen {
            moveQuick(dir)
            return
        }
        if fnDial != "OFF", fnActive() { fnStep(fnDial, dir); return }    // FN on: the dial runs its own job
        stepMode(currentMode, dir)
    }

    func direct(_ m: String, _ dir: Int) {
        if let i = Self.modes.firstIndex(of: m) { mode = i }
        menuOpen = false
        stepMode(m, dir)
    }

    func nextMode() {
        if optionMode != nil { commitOption(); return }
        if gripSetupOpen { gripPress(); return }
        if galleryOpen { if !GalleryStore.shared.items.isEmpty { galleryFull.toggle() }; return }
        if settingsOpen { activateTile(); return }
        mode = (mode + 1) % Self.modes.count
    }

    // MARK: settings grid
    /// Page 0 = the nine groups, 1… = the tiles of one group.
    var settingsTiles: [String] {
        Self.settingsGroups.indices.contains(settingsPage - 1) ? Self.settingsGroups[settingsPage - 1].tiles : Self.settingsGroups.map { $0.name }
    }
    var selectedTile: String { let t = settingsTiles; return t[max(0, min(t.count - 1, settingsSel))] }

    /// Back to the nine groups, on the one we were in.
    func settingsHome() {
        guard settingsPage > 0 else { return }
        settingsSel = settingsPage - 1; settingsPage = 0
    }

    /// RESET asks for a long press (finger) or a second press (dial).
    func askReset() {
        guard Date().timeIntervalSince(resetAt) > 1.5 else { return }
        say("HOLD TO RESET"); Haptics.tick()
    }

    func openSettings() {
        menuOpen = false; galleryOpen = false; gripSetupOpen = false; lensCaseOpen = false; optionMode = nil
        countdownEnd = nil
        settingsHome()
        settingsOpen = true
        Haptics.tap()
    }

    func tapTile(_ i: Int) {
        settingsSel = i        // one tap opens it
        activateTile()
    }

    func activateTile() {
        let t = selectedTile
        if settingsPage == 0 { settingsPage = settingsSel + 1; settingsSel = 0; Haptics.tap(); return }
        switch t {
        case "GRIP": openGrip(); return
        case "LEARN": openGrip(devices: true); return
        case "LUT+": importerOpen = true
        case "3DIMPORT": openSpatialImport()
        case "GALLERY": settingsOpen = false; openGallery()
        case "RESET":
            if Date().timeIntervalSince(resetArmed) < 3 { resetArmed = .distantPast; resetAll() } else { resetArmed = Date(); say("PRESS AGAIN = RESET") }
        case "LENSTEST": testOpen = true; Sounds.shared.safe("unfold")
        case "BACKUP": backupOpen = true; Sounds.shared.safe("unfold")
        case "HINATA": hinataOpen = true
        case "PERMS": permsOpen = true; Sounds.shared.safe("unfold")
        case "WIDGET": widgetOpen = true; Sounds.shared.safe("unfold")
        case "NAME": askText("NAME")
        case "ABOUT":
            let route = device?.isVirtualDevice == true ? "MULTI" : "LOCKED"
            toast = "V\(Self.version) • \(route) • \(Self.mpOf(photoOut.maxPhotoDimensions))MP"
            DispatchQueue.main.asyncAfter(deadline: .now() + 5) { self.toast = "" }
        default: openOptions(t)
        }
        Haptics.tap()
    }

    func resetAll() {
        resetAt = Date()
        let w = manualActive
        evIdx = 9; shIdx = 0; isoIdx = 0; wbIdx = 0; fxIdx = 0; mistIdx = 0; flashIdx = 0; ratioIdx = 0; gridIdx = 1
        manualChanged(from: w) { applyExposure(); applyWB() }
        updatePreviewLook(); save()
        toast = "RESET"; DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { self.toast = "" }
    }

    func tileValue(_ t: String) -> String {
        switch t {
        case "GRIP": return grip.knobs.count == 1 ? "1 KNOB" : "\(grip.knobs.count) KNOBS"
        case "LEARN": return "LEARN"
        case "LUT+": return "IMPORT"
        case "3DIMPORT": return "PICK"
        case "GALLERY": return "\(GalleryStore.shared.items.count)"
        case "RESET": return "HOLD"
        case "PERMS": return "ACCESS"
        case "WIDGET": return OSMKShare.photoPinned == nil ? "NEWEST" : "PINNED"
        case "LENSTEST": return "3 LENSES"
        case "BACKUP": return "PC"
        case "HINATA": return "SUN"
        case "GPS": return !Locator.shared.allowed ? "NO ACCESS" : (Locator.shared.on ? "ON" : "OFF")
        case "ABOUT": return Self.version
        case "NAME": return ledName
        case "BODY": return Theme.bodyNames[Theme.bodyIdx]
        case "DOTS": return Theme.dotNames[Theme.dotIdx]
        case "SLIDER": return stripTarget
        case "UI": return uiMode
        case "SHUTFX": return Self.shutFxNames[max(0, min(1, shutFx))]
        case "TIMER": return timerSecs == 0 ? "OFF" : "\(timerSecs)S"
        case "QUICK": return "\(quickItems.count) ITEMS"
        case "PILL": return Self.pillNames[max(0, min(3, pillStyle))]
        case "EV": return label("EV")
        case "SHUTTER": return shIdx == 0 ? "AUTO" : label("SHUTTER")
        case "ISO": return isoIdx == 0 ? "AUTO" : label("ISO").replacingOccurrences(of: "ISO", with: "")
        case "WB": return wbIdx == 0 ? "AUTO" : "\(Self.wbValues[wbIdx])K"
        case "FILE": return label("FILE") + " " + label("MP").replacingOccurrences(of: "MP", with: "")
        case "ZOOM": return zoomDisplay
        default:
            let l = label(t)
            for p in ["SOUND ", "FLIP ", "WB ", "ZOOM ", "FX ", "FLASH "] where l.hasPrefix(p) { return String(l.dropFirst(p.count)) }
            return l
        }
    }

    /// Text for the big display above the dial.
    var topText: String {
        if galleryOpen {
            let items = GalleryStore.shared.items
            guard items.indices.contains(gallerySel) else { return "----" }
            return items[gallerySel].lib == true ? "PHOTOS" : String(format: "%04d", items[gallerySel].number)
        }
        if menuOpen, let q = quickCurrent { return q.value }
        if gripSetupOpen { return "GRIP" }
        if settingsOpen { return settingsPage == 0 ? selectedTile : (Self.tileTitles[selectedTile] ?? selectedTile) }
        return label(currentMode)
    }

    var dialLabel: String {
        if lensCaseOpen { return "LENS" }
        if galleryOpen { return "BROWSE" }
        if settingsOpen || gripSetupOpen { return "MOVE" }
        return menuOpen ? "MENU" : currentMode
    }

    // MARK: gallery
    func openGallery() {
        menuOpen = false; settingsOpen = false; gripSetupOpen = false; lensCaseOpen = false; optionMode = nil
        galleryZoom = 1; gallerySel = 0; galleryFull = false; selecting = false; galleryOpen = true
        Haptics.tap()
    }

    func galleryMove(_ dir: Int) {
        let n = GalleryStore.shared.items.count
        guard n > 0 else { return }
        gallerySel = max(0, min(n - 1, gallerySel + dir)); galleryZoom = 1
    }

    /// Shown on the LED strip while the gallery is open.
    var galleryInfo: String? {
        guard galleryOpen else { return nil }
        let items = GalleryStore.shared.items
        guard items.indices.contains(gallerySel) else { return "NO PHOTO" }
        let r = items[gallerySel]
        return r.meta + " • " + r.look
    }

    func shareShot(_ r: ShotRecord) {
        if let s = r.stereo { shareStereo(r, s); return }
        openExport([r])
    }

    func deleteShot(_ r: ShotRecord) {
        if r.imported {                                   // taken with Apple's camera: only leave B•CAM, never touch the original
            GalleryStore.shared.remove(r.id)
            let left = GalleryStore.shared.items.count
            if left == 0 { galleryFull = false }
            galleryZoom = 1; gallerySel = max(0, min(gallerySel, left - 1))
            say("REMOVED • ORIGINAL KEPT")
            return
        }
        guard let a = GalleryStore.asset(r.id) else {
            GalleryStore.shared.remove(r.id)
            gallerySel = max(0, min(gallerySel, GalleryStore.shared.items.count - 1))
            if GalleryStore.shared.items.isEmpty { galleryFull = false }
            return
        }
        PHPhotoLibrary.shared().performChanges({ PHAssetChangeRequest.deleteAssets([a] as NSArray) }) { ok, _ in
            DispatchQueue.main.async {
                if ok {
                    GalleryStore.shared.remove(r.id)
                    let left = GalleryStore.shared.items.count       // stay in the big view on the next photo
                    if left == 0 { self.galleryFull = false }
                    self.galleryZoom = 1
                    self.gallerySel = max(0, min(self.gallerySel, left - 1))
                }
            }
        }
    }

    // MARK: LUT library
    /// Re-scans Documents/LUTs (called at launch and whenever the app comes back to the front,
    /// so renames / new files from the Files app show up). Keeps the current look by id.
    func reloadLooks() {
        processQ.async {
            let l = LUTImport.loadLibrary()
            DispatchQueue.main.async {
                let keep = self.looks.indices.contains(self.lookIdx) && self.looks.count > 1 ? self.looks[self.lookIdx].id
                                                                                             : (self.store.string(forKey: "bcam.lookID") ?? "")
                self.looks = l
                if let i = l.firstIndex(where: { $0.id == keep }) { self.lookIdx = i }
                else if self.lookIdx >= l.count { self.lookIdx = 0 }
                self.updatePreviewLook()
            }
        }
    }

    // MARK: LUT import
    func importLUTs(_ urls: [URL]) {
        processQ.async {
            let names = LUTImport.importFiles(urls)
            let l = LUTImport.loadLibrary()
            DispatchQueue.main.async {
                self.looks = l
                if let first = names.first, let i = l.firstIndex(where: { $0.name == LUTImport.displayName(first) }) { self.lookIdx = i }
                self.updatePreviewLook()
                self.save()
                self.toast = names.isEmpty ? "LUT NOT SUPPORTED" : "LUT ADDED: " + names.joined(separator: ", ")
                DispatchQueue.main.asyncAfter(deadline: .now() + 3) { self.toast = "" }
            }
        }
    }

    // MARK: centre key (press-and-hold = settings / shortcut layer)
    func centerDown() {
        centerHeld = true
        centerConsumed = false
        let t = Date()
        centerDownAt = t
        _ = t // dial centre = click only; settings live on the ••• key
    }

    /// FN key (left of the top display): hold while turning a knob = shortcut layer 2.
    /// Tap = latch layer 2 on/off (easier one-handed); hold + turn = momentary.
    func fnDown() { menuKeyHeld = true; menuKeyUsed = false; fnDownAt = Date() }

    /// FN latched, or held while something turns (then the tap that lifts it is not a latch).
    func fnActive() -> Bool {
        if menuKeyHeld { menuKeyUsed = true; return true }
        return fnLatched
    }
    func fnStep(_ t: String, _ d: Int) {
        if t == "ZOOM" { setZoom(zoom * pow(1.06, CGFloat(d))) } else { stepMode(t, d) }
        stripShown = t; stripUntil = Date().addingTimeInterval(1.2)
        save(); objectWillChange.send()
    }

    func fnUp() {
        menuKeyHeld = false
        if menuKeyUsed { menuKeyUsed = false; return }
        guard Date().timeIntervalSince(fnDownAt) < 0.6 else { return }
        fnLatched.toggle()
        toast = fnLatched ? "FN ON" : "FN OFF"
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { if self.toast.hasPrefix("FN") { self.toast = "" } }
    }

    /// Setting key (name pill in CAMERA, gear in PHONE): press = full settings, or one step back out of what is open.
    /// Swiping the key right → left opens the quick menu instead (see quickSwipe).
    func menuUp() {
        if lensCaseOpen { lensCaseOpen = false; return }
        if optionMode != nil { closeOptions(); return }
        if menuOpen { menuOpen = false; return }
        if gripSetupOpen { gripBack(); return }
        if settingsOpen { if settingsPage > 0 { settingsHome(); Haptics.tap() } else { settingsOpen = false } } else { openSettings() }
    }

    func centerUp() {
        centerHeld = false
        if centerConsumed { centerConsumed = false; return }
        centerPress()
    }

    func stepMode(_ m: String, _ dir: Int) {
        func cyc(_ v: Int, _ n: Int) -> Int { n <= 0 ? 0 : ((v + dir) % n + n) % n }
        func clampStep(_ v: Int, _ n: Int) -> Int { max(0, min(n - 1, v + dir)) }
        switch m {
        case "EV": evIdx = clampStep(evIdx, Self.evValues.count); applyExposure()
        case "SHUTTER": let w = manualActive; shIdx = clampStep(shIdx, shValues.count + 1); manualChanged(from: w) { applyExposure() }
        case "ISO": let w = manualActive; isoIdx = clampStep(isoIdx, isoValues.count + 1); manualChanged(from: w) { applyExposure() }
        case "WB": let w = manualActive; wbIdx = clampStep(wbIdx, Self.wbValues.count); manualChanged(from: w) { applyWB() }
        case "LOOK": stepLook(dir)
        case "MODE", "FX", "FLASH", "VRES", "FPS", "FAVONLY", "MIST", "3DVIEWS", "3DDEPTH", "3DSPEED", "3DOUT", "3DSWAP", "CIRCLEBG":
            let n = optionList(m).count
            pick(m, ((currentOption(m) + dir) % n + n) % n)
        case "RATIO": ratioIdx = cyc(ratioIdx, Self.ratios.count)
        case "FILE": fileIdx = cyc(fileIdx, Self.files.count); applyProRAW()
        case "MP": let l = optionList("MP"); if !l.isEmpty { pick("MP", cyc(currentOption("MP"), l.count)) }
        case "GRID": gridIdx = cyc(gridIdx, Self.grids.count)
        case "LENS":
            guard lenses.count > 1 else { break }
            selectLens(cyc(lensIdx, lenses.count))
        case "ZOOM": stepZoom(dir)
        case "FLIP":
            flipFront.toggle()
            let f = flipFront
            sessionQ.async { self.applyMirroringLocked(front: self.device?.position == .front, flip: f) }
        case "SOUND": Sounds.shared.enabled.toggle()
        case "WMARK": let n = WatermarkStyle.allCases.count; wmStyle = ((wmStyle + dir) % n + n) % n
        case "WMTHEME": let n = WatermarkTheme.allCases.count; WatermarkTheme.current = WatermarkTheme(rawValue: ((WatermarkTheme.current.rawValue + dir) % n + n) % n) ?? .carbonGloss
        case "KEEP": keepOriginal.toggle()
        default: break
        }
        objectWillChange.send()
        save()
    }

    /// Centre button of the dial: back to default for the current setting / close menu.
    func centerPress() {
        if optionMode != nil { closeOptions(); return }
        if lensCaseOpen { lensCaseOpen = false; return }
        if gripSetupOpen { gripBack(); return }
        if galleryOpen {
            guard !GalleryStore.shared.items.isEmpty else { return }
            if selecting { let l = GalleryStore.shared.items; if l.indices.contains(gallerySel) { toggle(l[gallerySel]) }; return }
            if !galleryFull { galleryZoom = 1; galleryFull = true }
            else { galleryZoom = galleryZoom >= 4 ? 1 : galleryZoom * 2 }
            Haptics.tick(); return
        }
        if settingsOpen { if settingsPage > 0 { settingsHome(); Haptics.tap() } else { settingsOpen = false }; return }
        if menuOpen { menuOpen = false; return }
        switch currentMode {
        case "EV": evIdx = 9; applyExposure()
        case "SHUTTER": let w = manualActive; shIdx = 0; manualChanged(from: w) { applyExposure() }
        case "ISO": let w = manualActive; isoIdx = 0; manualChanged(from: w) { applyExposure() }
        case "WB": let w = manualActive; wbIdx = 0; manualChanged(from: w) { applyWB() }
        case "LOOK": lookIdx = 0; updatePreviewLook()
        case "RATIO": ratioIdx = 0
        case "GRID": gridIdx = 0
        case "ZOOM": setZoom(zoomBase)
        default: break
        }
        save()
    }

    // MARK: zoom / mirroring
    func stepZoom(_ dir: Int) {
        var z = zoom * pow(1.09, CGFloat(dir))
        // gentle snap onto the lens presets so 1X / 2X / 4X land exactly
        let front = lenses.indices.contains(lensIdx) && lenses[lensIdx].device.position == .front
        for p in lenses where (p.device.position == .front) == front { if let pz = p.zoom, abs(z - pz) / pz < 0.045 { z = pz } }
        setZoom(z)
    }

    func setZoom(_ z: CGFloat) {
        zoom = clampZoom(z)
        applyRoute(animated: true, rate: 2.5)   // slow ramp = smooth glide between knob clicks
    }

    /// sessionQ
    func applyMirroringLocked(front: Bool, flip: Bool) {
        for c in [videoOut.connection(with: .video), photoOut.connection(with: .video)].compactMap({ $0 }) {
            if c.isVideoMirroringSupported {
                c.automaticallyAdjustsVideoMirroring = false
                c.isVideoMirrored = front && flip
            }
        }
    }

    /// Swipe up/down on the viewfinder: front ↔ back camera.
    func toggleFront() {
        guard !lenses.isEmpty else { return }
        if stereoMode || trioMode { say(trioMode ? "TRIO • BACK CAMERA ONLY" : "3D • BACK CAMERA ONLY"); return }
        let isFront = lenses.indices.contains(lensIdx) && lenses[lensIdx].device.position == .front
        let target: Int?
        if isFront {
            target = lenses.indices.contains(lastBackIdx) ? lastBackIdx : 0
        } else {
            lastBackIdx = lensIdx
            target = lenses.firstIndex { $0.device.position == .front }
        }
        guard let t = target, t != lensIdx else { return }
        afTarget = nil
        selectLens(t)
        Haptics.tap()
    }

    // MARK: labels
    static func shutterLabel(_ s: Double) -> String {
        guard s.isFinite, s > 0, s < 100_000 else { return "--" }
        return s >= 0.95 ? "\(Int(s.rounded()))\"" : "1/\(Int((1 / s).rounded()))"
    }

    func label(_ m: String) -> String {
        switch m {
        case "EV":
            let v = Self.evValues[evIdx]
            return (v >= 0 ? "+" : "") + String(format: "%.1fEV", v)
        case "SHUTTER":
            if shIdx == 0 { return "S AUTO" }
            return shValues.indices.contains(shIdx - 1) ? Self.shutterLabel(shValues[shIdx - 1]) : "--"
        case "ISO":
            if isoIdx == 0 { return "ISO AUTO" }
            return isoValues.indices.contains(isoIdx - 1) ? "ISO\(isoValues[isoIdx - 1])" : "ISO--"
        case "SOUND": return Sounds.shared.enabled ? "SOUND ON" : "SOUND OFF"
        case "WMARK": return (WatermarkStyle(rawValue: wmStyle) ?? .off).label
        case "WMTHEME": return WatermarkTheme.current.label
        case "MODE": return Self.modeNames[captureMode]
        case "MIST": return Mist.names[mistIdx]
        case "3DVIEWS": return Wiggle.viewNames[max(0, min(1, stereoViews))]
        case "3DDEPTH": return StereoPair.depthNames[max(0, min(2, stereoDepth))]
        case "3DSPEED": return Wiggle.speedNames[max(0, min(2, stereoSpeed))]
        case "3DOUT": return Wiggle.outNames[max(0, min(1, stereoOut))]
        case "3DSWAP": return stereoSwap ? "R • L" : "L • R"
        case "CIRCLEBG": return Self.circleNames[max(0, min(2, circleBG))]
        case "FX": return "FX " + Self.fxNames[max(0, min(Self.fxNames.count - 1, fxIdx))]
        case "GRAIN": return FilmFX.sizeNames[max(0, min(3, FilmFX.size))]
        case "GRAINAMT": return FilmFX.amountNames[max(0, min(2, FilmFX.amount))]
        case "FLASH": return "FLASH " + Self.flashNames[max(0, min(2, flashIdx))]
        case "VRES": return Self.vresNames[max(0, min(1, vresIdx))]
        case "FPS": return "\(Self.fpsValues[max(0, min(2, fpsIdx))]) FPS"
        case "FAVONLY": return favOnly ? "★ ONLY" : "ALL"
        case "KEEP": return keepOriginal ? "ON" : "OFF"
        case "HDR": return hdrOn ? "ON" : "OFF"
        case "LUTTURN": return favTurn ? "★ ONLY" : "ALL"
        case "FNDIAL": return fnDial
        case "FNSTRIP": return fnStrip
        case "ZOOM": return "ZOOM " + zoomDisplay
        case "FLIP": return flipFront ? "FLIP ON" : "FLIP OFF"
        case "WB": return "WB " + (wbIdx == 0 ? "AUTO" : "\(Self.wbValues[wbIdx])K")
        case "LOOK": return looks.indices.contains(lookIdx) ? looks[lookIdx].name : "STD"
        case "RATIO": return Self.ratioNames[max(0, min(Self.ratioNames.count - 1, ratioIdx))]
        case "FILE": return Self.files[fileIdx]
        case "MP" where trioMode: return trioBig ? "48MP" : "12MP"
        case "MP": return mpValues.indices.contains(mpIdx) ? "\(Self.mpOf(mpValues[mpIdx]))MP" : "--MP"
        case "GRID": return Self.grids.indices.contains(gridIdx) ? Self.grids[gridIdx] : "OFF"
        case "LENS": return lenses.indices.contains(lensIdx) ? lenses[lensIdx].label : "--"
        default: return ""
        }
    }


    var shutterDisplay: String { shIdx == 0 ? Self.shutterLabel(liveShutter) : label("SHUTTER") }
    var isoDisplay: String { isoIdx == 0 ? "ISO\(Self.safeInt(liveISO))" : label("ISO") }

    static func safeInt(_ v: Float) -> Int { v.isFinite ? Int(max(-1_000_000, min(1_000_000, v)).rounded()) : 0 }

    // MARK: device settings
    func applyExposure() {
        snapExposure()
        sessionQ.async { [weak self] in if let d = self?.device { self?.applyExposureLocked(d) } }
    }

    /// main: remember the wanted exposure as numbers
    func snapExposure() {
        expSnap.ev = Self.evValues[evIdx]
        expSnap.sh = (shIdx > 0 && shIdx <= shValues.count) ? shValues[shIdx - 1] : nil
        expSnap.iso = (isoIdx > 0 && isoIdx <= isoValues.count) ? Float(isoValues[isoIdx - 1]) : nil
        expSnap.wb = Self.wbValues[max(0, min(Self.wbValues.count - 1, wbIdx))]
    }

    /// sessionQ. Manual ISO is matched for brightness across lenses: a slower lens gets proportionally more gain.
    func applyExposureLocked(_ d: AVCaptureDevice) {
        let sh = expSnap.sh, iso = expSnap.iso, ev = expSnap.ev
        guard (try? d.lockForConfiguration()) != nil else { return }
        defer { d.unlockForConfiguration() }
        if sh == nil && iso == nil {
            if d.isExposureModeSupported(.continuousAutoExposure) { d.exposureMode = .continuousAutoExposure }
            d.setExposureTargetBias(max(d.minExposureTargetBias, min(d.maxExposureTargetBias, ev)), completionHandler: nil)
        } else if d.isExposureModeSupported(.custom) {
            let f = d.activeFormat
            var dur = sh.map { CMTime(seconds: $0, preferredTimescale: 1_000_000_000) } ?? d.exposureDuration
            dur = CMTimeMaximum(f.minExposureDuration, CMTimeMinimum(dur, f.maxExposureDuration))
            let mainAp = backPhysical.first(where: { $0.dev.deviceType == .builtInWideAngleCamera })?.dev.lensAperture ?? d.lensAperture
            let k = mainAp > 0 && d.lensAperture > 0 ? pow(d.lensAperture / mainAp, 2) : 1
            let i = max(f.minISO, min(f.maxISO, iso.map { $0 * k } ?? d.iso))
            d.setExposureTargetBias(0, completionHandler: nil)
            d.setExposureModeCustom(duration: dur, iso: i, completionHandler: nil)
        }
    }

    func applyWB() {
        snapExposure()
        sessionQ.async { [weak self] in if let d = self?.device { self?.applyWBLocked(d) } }
    }

    /// sessionQ
    func applyWBLocked(_ d: AVCaptureDevice) {
        let k = expSnap.wb
        do {
            guard (try? d.lockForConfiguration()) != nil else { return }
            defer { d.unlockForConfiguration() }
            if k == 0 {
                if d.isWhiteBalanceModeSupported(.continuousAutoWhiteBalance) { d.whiteBalanceMode = .continuousAutoWhiteBalance }
                return
            }
            guard d.isLockingWhiteBalanceWithCustomDeviceGainsSupported else { return }
            var g = d.deviceWhiteBalanceGains(for: AVCaptureDevice.WhiteBalanceTemperatureAndTintValues(temperature: Float(k), tint: 0))
            let m = d.maxWhiteBalanceGain
            g.redGain = max(1, min(m, g.redGain))
            g.greenGain = max(1, min(m, g.greenGain))
            g.blueGain = max(1, min(m, g.blueGain))
            d.setWhiteBalanceModeLocked(with: g, completionHandler: nil)
        }
    }

    /// Reads live values; in shutter- or ISO-priority, steers the automatic one toward the meter.
    func pollDevice() {
        ccTick()
        guard !resting, let d = device else { return }
        if let t = focusBeepAt {
            let e = Date().timeIntervalSince(t)
            if (e > 0.18 && !d.isAdjustingFocus) || e > 1.5 {
                focusBeepAt = nil
                Sounds.shared.playFocus()
                Haptics.tick()
            }
        }
        let iso = d.iso, dur = d.exposureDuration.seconds, off = d.exposureTargetOffset
        if iso.isFinite { liveISO = iso }
        if dur.isFinite && dur > 0 { liveShutter = dur }
        meterOffset = off.isFinite ? off : 0
        let shManual = shIdx > 0, isoManual = isoIdx > 0
        guard shManual != isoManual, d.exposureMode == .custom else { return }
        let err = d.exposureTargetOffset - Self.evValues[evIdx]
        guard err.isFinite, abs(err) > 0.15 else { return }
        let k = pow(2, -err * 0.6)
        sessionQ.async {
            guard (try? d.lockForConfiguration()) != nil else { return }
            defer { d.unlockForConfiguration() }
            let f = d.activeFormat
            if shManual {
                let i = max(f.minISO, min(f.maxISO, d.iso * k))
                d.setExposureModeCustom(duration: AVCaptureDevice.currentExposureDuration, iso: i, completionHandler: nil)
            } else {
                var dur = CMTimeMultiplyByFloat64(d.exposureDuration, multiplier: Float64(k))
                dur = CMTimeMaximum(f.minExposureDuration, CMTimeMinimum(dur, f.maxExposureDuration))
                d.setExposureModeCustom(duration: dur, iso: AVCaptureDevice.currentISO, completionHandler: nil)
            }
        }
    }

    /// point: normalised position inside the visible (cropped) picture, top-left origin.
    func tapFocus(_ point: CGPoint) {
        afTarget = point
        afStamp = Date()
        focusBeepAt = Date()
        let upright = renderer.turn
        let cs = PreviewRenderer.cropSize(frameAspect: upright ? 1 / frameAspect : frameAspect, ratio: renderer.ratio)
        var p = CGPoint(x: (1 - cs.width) / 2 + point.x * cs.width, y: (1 - cs.height) / 2 + point.y * cs.height)
        if upright { p = CGPoint(x: p.y, y: 1 - p.x) }          // back to sensor (landscape) coordinates
        sessionQ.async { [weak self] in
            guard let d = self?.device, (try? d.lockForConfiguration()) != nil else { return }
            defer { d.unlockForConfiguration() }
            if d.isFocusPointOfInterestSupported, d.isFocusModeSupported(.autoFocus) {
                d.focusPointOfInterest = p
                d.focusMode = .autoFocus
            }
            if d.isExposurePointOfInterestSupported, d.exposureMode == .continuousAutoExposure {
                d.exposurePointOfInterest = p
                d.exposureMode = .continuousAutoExposure
            }
            d.isSubjectAreaChangeMonitoringEnabled = true
        }
    }

    @objc func subjectChanged() {
        DispatchQueue.main.async { if !self.afLocked { self.afTarget = nil } }      // focus goes back to the middle, so does the "+"
        sessionQ.async { [weak self] in
            guard let d = self?.device, (try? d.lockForConfiguration()) != nil else { return }
            defer { d.unlockForConfiguration() }
            if d.isFocusModeSupported(.continuousAutoFocus) {
                d.focusPointOfInterest = CGPoint(x: 0.5, y: 0.5)
                d.focusMode = .continuousAutoFocus
            }
            d.isSubjectAreaChangeMonitoringEnabled = false
        }
    }

    func updatePreviewLook() {
        let look = looks.indices.contains(lookIdx) ? looks[lookIdx] : Look.standard
        let fx = fxIdx, mist = mistIdx
        videoQ.async { [weak self] in self?.previewFilter = look.makeFilter(); self?.fxLevel = fx; self?.mistLevel = mist }
    }

    func updateRenderRatio() {
        let r = Self.ratios[ratioIdx]
        let base = CGFloat(r.0) / CGFloat(r.1)
        renderer.ratio = renderer.turn ? 1 / base : base   // camera mode: viewfinder never rotates; the saved photo does
    }

    // MARK: capture
    func shoot() {
        if backToCamera() { return }
        let now = CACurrentMediaTime()
        guard now - lastShot > 0.45, device != nil, !trioBusy else { return }
        lastShot = now
        if videoMode { toggleRecording(); return }
        let screenFlashNeeded = wantsScreenFlash()
        let flashMode = screenFlashNeeded ? AVCaptureDevice.FlashMode.off : photoFlashMode()
        if screenFlashNeeded { screenFlash(on: true) }
        Haptics.shutter()
        Sounds.shared.playShutter()
        var job = ShotJob(look: looks.indices.contains(lookIdx) ? looks[lookIdx] : Look.standard,
                          ratio: Self.ratios[ratioIdx], heif: fileIdx != 1,
                          wm: WatermarkStyle(rawValue: wmStyle) ?? .off, keepOriginal: keepOriginal, number: shots + 1, fx: fxIdx,
                          lens: isFrontLens || stereoMode || trioMode ? nil : lensName, focal: Int(focalNow.rounded()),
                          circle: isCircle ? circleBG : nil, stereo: stereoMode, angle: captureAngle,
                          focus: shotFocus(), swap: stereoSwap, cam: stereoCam, mist: mistIdx, trio: trioMode, place: Locator.shared.current)
        job.hdr = hdrOn && fileIdx != 1
        if !job.stereo && !job.trio { job.raw = [0, 0, 1, 2, 1, 2][max(0, min(5, fileIdx))]; job.rawOnly = fileIdx >= 4 }
        let dims: CMVideoDimensions? = mpValues.indices.contains(mpIdx) ? mpValues[mpIdx] : nil
        let angle = captureAngle
        if job.trio { shootTrio(job); return }
        if job.stereo { sessionQ.async { self.captureStereo(job, flash: flashMode) }; return }
        sessionQ.asyncAfter(deadline: .now() + (screenFlashNeeded ? 0.35 : 0)) {
            var job = job
            let codec: AVVideoCodecType = job.heif ? .hevc : .jpeg
            // RAW: the DNG of this lens (ProRAW, or the sensor's own Bayer RAW) plus the finished HEIF, in one press
            let types = self.photoOut.availableRawPhotoPixelFormatTypes
            var rawType: OSType?
            if job.raw == 2 { rawType = types.first(where: { AVCapturePhotoOutput.isAppleProRAWPixelFormat($0) }) }
            if job.raw == 1 { rawType = types.first(where: { AVCapturePhotoOutput.isBayerRAWPixelFormat($0) }) }
            if job.raw > 0 && rawType == nil {
                job.raw = 0; job.rawOnly = false
                DispatchQueue.main.async { self.toast = "RAW NOT ON THIS LENS · HEIF ONLY"; DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) { self.toast = "" } }
            }
            let s: AVCapturePhotoSettings
            if let rt = rawType, job.rawOnly {
                s = AVCapturePhotoSettings(rawPixelFormatType: rt)
            } else if let rt = rawType, self.photoOut.availablePhotoCodecTypes.contains(.hevc) {
                s = AVCapturePhotoSettings(rawPixelFormatType: rt, processedFormat: [AVVideoCodecKey: AVVideoCodecType.hevc])
            } else {
                if rawType != nil { job.raw = 0; job.rawOnly = false }
                s = self.photoOut.availablePhotoCodecTypes.contains(codec)
                    ? AVCapturePhotoSettings(format: [AVVideoCodecKey: codec]) : AVCapturePhotoSettings()
            }
            if self.photoOut.isShutterSoundSuppressionSupported { s.isShutterSoundSuppressionEnabled = true }
            // the size asked for must be one the camera's CURRENT format offers (after a lens switch the list
            // can be different: asking for an old size crashed with NSInvalidArgumentException)
            if let dims = dims {
                let cap = self.photoOut.maxPhotoDimensions
                let dev = self.session.inputs.compactMap { ($0 as? AVCaptureDeviceInput)?.device }.first { $0.hasMediaType(.video) }
                let offered = dev?.activeFormat.supportedMaxPhotoDimensions ?? []
                let ok = offered.contains { $0.width == dims.width && $0.height == dims.height }
                if ok && Int(dims.width) * Int(dims.height) <= Int(cap.width) * Int(cap.height) { s.maxPhotoDimensions = dims }
                else if let fit = offered.filter({ Int($0.width) * Int($0.height) <= Int(cap.width) * Int(cap.height) })
                            .min(by: { abs(Int($0.width) * Int($0.height) - Int(dims.width) * Int(dims.height)) < abs(Int($1.width) * Int($1.height) - Int(dims.width) * Int(dims.height)) }) {
                    s.maxPhotoDimensions = fit
                }
            }
            s.photoQualityPrioritization = job.raw == 1 ? .speed : .balanced
            s.flashMode = flashMode
            if screenFlashNeeded { DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { self.screenFlash(on: false) } }
            if let c = self.photoOut.connection(with: .video), c.isVideoRotationAngleSupported(angle) {
                c.videoRotationAngle = angle
            }
            guard self.session.isRunning, self.photoOut.connection(with: .video)?.isActive == true else { return }
            self.jobs[s.uniqueID] = job
            self.photoOut.capturePhoto(with: s, delegate: self)
        }
    }

    /// The "+" as a point in the saved (upright) picture.
    func shotFocus() -> CGPoint {
        guard let p = afTarget else { return CGPoint(x: 0.5, y: 0.5) }
        // viewfinder is landscape while the phone may be held upright (CAMERA mode): turn the point along with the photo
        let shown = renderer.turn ? 1 : 0, want = (((Int(captureAngle.isFinite ? captureAngle.rounded() : 0) / 90) % 4) + 4) % 4
        switch ((want - shown) % 4 + 4) % 4 {
        case 1: return CGPoint(x: 1 - p.y, y: p.x)
        case 2: return CGPoint(x: 1 - p.x, y: 1 - p.y)
        case 3: return CGPoint(x: p.y, y: 1 - p.x)
        default: return p
        }
    }

    static func crop(_ img: CIImage, ratio: (Int, Int)) -> CIImage {
        let e = img.extent
        var r = CGFloat(ratio.0) / CGFloat(ratio.1)
        if e.height > e.width { r = 1 / r }
        var w = e.width, h = e.height
        if w / h > r { w = h * r } else { h = w / r }
        let rect = CGRect(x: e.midX - w / 2, y: e.midY - h / 2, width: w, height: h).integral.intersection(e)
        return img.cropped(to: rect).transformed(by: CGAffineTransform(translationX: -rect.minX, y: -rect.minY))
    }

    func process(_ data: Data, job: ShotJob, raw: Data? = nil) {
        guard var img = CIImage(data: data, options: [.applyOrientationProperty: true]) else { return }
        // HDR: the camera's gain map, cut to the same frame, goes back into the HEIF so highlights shine on HDR screens
        var gain: CIImage?
        if job.hdr, job.heif, job.circle == nil, job.fx == 0,
           let g = CIImage(data: data, options: [.auxiliaryHDRGainMap: true, .applyOrientationProperty: true]) {
            gain = Self.crop(g, ratio: job.ratio)
        }
        var props = img.properties
        props[kCGImagePropertyOrientation as String] = 1
        if var tiff = props[kCGImagePropertyTIFFDictionary as String] as? [String: Any] {
            tiff[kCGImagePropertyTIFFOrientation as String] = 1
            props[kCGImagePropertyTIFFDictionary as String] = tiff
        }
        // lens from the case → EXIF lens model + focal length in 35 mm
        if var ex = props[kCGImagePropertyExifDictionary as String] as? [String: Any] {
            if let l = job.lens { ex[kCGImagePropertyExifLensModel as String] = "OSMK \(l)" }
            if job.focal > 0 { ex[kCGImagePropertyExifFocalLenIn35mmFilm as String] = job.focal }
            props[kCGImagePropertyExifDictionary as String] = ex
        }
        if let l = job.place { props[kCGImagePropertyGPSDictionary as String] = Locator.exif(l) }
        img = job.look.apply(Mist.apply(img, level: job.mist))        // filter on the lens first, then the film
        img = Self.crop(img, ratio: job.ratio)
        img = Self.applyFX(img, level: job.fx)
        if let c = job.circle { img = CircleMask.apply(img, background: c) }
        img = img.settingProperties(props)
        let clear = job.circle == 2 && job.wm == .off
        var heifOpts: [CIImageRepresentationOption: Any] = [:]
        if let g = gain { heifOpts[.hdrGainMapImage] = g }
        let cs = CGColorSpace(name: CGColorSpace.displayP3) ?? CGColorSpaceCreateDeviceRGB()
        func encode(_ i: CIImage) -> Data? {
            clear ? ciContext.pngRepresentation(of: i, format: .RGBA8, colorSpace: cs, options: [:]) :
            job.heif ? ciContext.heifRepresentation(of: i, format: .RGBA8, colorSpace: cs, options: heifOpts)
                     : ciContext.jpegRepresentation(of: i, colorSpace: cs, options: [:])
        }

        // EXIF → watermark / gallery text
        let exif = props[kCGImagePropertyExifDictionary as String] as? [String: Any] ?? [:]
        let t = exif[kCGImagePropertyExifExposureTime as String] as? Double ?? 0
        let iso = (exif[kCGImagePropertyExifISOSpeedRatings as String] as? [Int])?.first ?? 0
        let fnum = exif[kCGImagePropertyExifFNumber as String] as? Double ?? 0
        let mp = Int((Double(img.extent.width) * Double(img.extent.height) / 1_000_000).rounded())
        let lensTxt = job.focal > 0 ? (job.lens.map { "\($0) \(job.focal)MM • " } ?? "\(job.focal)MM • ") : ""
        let meta = lensTxt + "\(Self.shutterLabel(t)) • ISO\(iso) • F" + String(format: "%.1f", fnum)
        let df = DateFormatter(); df.locale = Locale(identifier: "en_US_POSIX"); df.dateFormat = "yyyy.MM.dd HH:mm"
        let lookName = job.look.name

        var original: Data?
        var finalData: Data?
        if job.wm != .off, let cg = ciContext.createCGImage(img, from: img.extent, format: .RGBA8, colorSpace: cs),
           let marked = Watermark.render(cg, style: job.wm,
                                         info: WatermarkInfo(line1: meta + " • \(mp)MP", look: lookName, date: df.string(from: Date()))) {
            finalData = encode(CIImage(cgImage: marked).settingProperties(props))
            if job.keepOriginal { original = encode(img) }
        }
        if finalData == nil { finalData = encode(img) }
        guard let out = finalData else { return }

        var newID: String?
        PHPhotoLibrary.shared().performChanges({
            if let o = original {
                let r = PHAssetCreationRequest.forAsset()
                r.addResource(with: .photo, data: o, options: nil); r.location = job.place
            }
            let req = PHAssetCreationRequest.forAsset()
            req.addResource(with: .photo, data: out, options: nil)
            if let r = raw {                                                      // the DNG rides along: Photos shows one item, RAW inside
                let o = PHAssetResourceCreationOptions(); o.originalFilename = String(format: "OSMK_%04d.DNG", job.number)
                req.addResource(with: .alternatePhoto, data: r, options: o)
            }
            req.location = job.place
            newID = req.placeholderForCreatedAsset?.localIdentifier
        }, completionHandler: { ok, err in
            if ok, let id = newID {
                GalleryStore.shared.add(ShotRecord(id: id, number: job.number, date: Date(), meta: meta, look: lookName))
            } else if let r = raw {                                               // Photos refused the pair: keep both, apart
                PHPhotoLibrary.shared().performChanges({ PHAssetCreationRequest.forAsset().addResource(with: .photo, data: out, options: nil) })
                self.saveRawOnly(r, job: job)
            } else if let e = err {
                DispatchQueue.main.async { self.say("NOT SAVED " + e.localizedDescription.uppercased(), 4) }
            }
        })
        var thumb: UIImage?
        if let ui = UIImage(data: out) {
            let s = 1600 / max(ui.size.width, ui.size.height)
            thumb = ui.preparingThumbnail(of: CGSize(width: ui.size.width * s, height: ui.size.height * s))
        }
        if OSMKShare.photoPinned == nil, let cg = thumb?.cgImage {        // the widgets show the newest photo, unless one is pinned
            let df = DateFormatter(); df.dateFormat = "yyyy.MM.dd"; let tf = DateFormatter(); tf.dateFormat = "HH:mm"
            OSMKShare.savePhoto(cg, info: ["meta": meta, "look": lookName, "date": df.string(from: Date()), "time": tf.string(from: Date()),
                                           "place": OSMKShare.place()?.name ?? ""])
            WidgetCenter.shared.reloadAllTimelines()
        }
        DispatchQueue.main.async {
            self.lastPhoto = thumb
            self.shots += 1
            self.save()
        }
    }

    /// FILE › RAW / PRORAW: the DNG as the photo itself (no LUT: it is the sensor's own picture, to develop later).
    func saveRawOnly(_ dng: Data, job: ShotJob) {
        var newID: String?
        let name = String(format: "OSMK_%04d.DNG", job.number)
        PHPhotoLibrary.shared().performChanges({
            let o = PHAssetResourceCreationOptions(); o.originalFilename = name
            let req = PHAssetCreationRequest.forAsset()
            req.addResource(with: .photo, data: dng, options: o)
            req.location = job.place
            newID = req.placeholderForCreatedAsset?.localIdentifier
        }, completionHandler: { ok, err in
            if ok, let id = newID {
                GalleryStore.shared.add(ShotRecord(id: id, number: job.number, date: Date(), meta: job.raw == 2 ? "PRORAW" : "RAW", look: "RAW"))
            } else {
                DispatchQueue.main.async { self.say("RAW NOT SAVED " + (err?.localizedDescription.uppercased() ?? ""), 4) }
            }
        })
        // a small picture for the thumbnail, from the DNG itself
        var thumb: UIImage?
        if let f = CIRAWFilter(imageData: dng, identifierHint: "com.adobe.raw-image") {
            f.scaleFactor = Float(min(1, 1600 / max(1, Double(max(f.nativeSize.width, f.nativeSize.height)))))
            if let o = f.outputImage, let cg = ciContext.createCGImage(o, from: o.extent) { thumb = UIImage(cgImage: cg) }
        }
        DispatchQueue.main.async {
            if let t = thumb { self.lastPhoto = t }
            self.shots += 1
            self.save()
        }
    }

    // MARK: persistence
    let keys = ["mode", "ev", "sh", "iso", "wb", "look", "ratio", "file", "mp", "grid", "lens2", "shots"]

    func save() {
        if Thread.isMainThread { syncControls() }
        UserDefaults.standard.set(mpWant, forKey: "bcam.mpWant")
        store.set(expSnap.sh ?? 0, forKey: "bcam.shVal"); store.set(expSnap.iso ?? 0, forKey: "bcam.isoVal")
        let v = [mode, evIdx, shIdx, isoIdx, wbIdx, lookIdx, ratioIdx, fileIdx, mpIdx, gridIdx, lensIdx, shots]
        for (k, x) in zip(keys, v) { store.set(x, forKey: "bcam." + k) }
        store.set(flipFront, forKey: "bcam.flip")
        if looks.indices.contains(lookIdx), looks.count > 1 { store.set(looks[lookIdx].id, forKey: "bcam.lookID") }
        store.set(wmStyle, forKey: "bcam.wm")
        for (k, v) in [("fx", fxIdx), ("flash", flashIdx), ("vres", vresIdx), ("fps", fpsIdx)] { store.set(v, forKey: "bcam." + k) }
        store.set(videoMode, forKey: "bcam.video")
        store.set(stereoMode || trioMode, forKey: "bcam.was3D")
        store.set(favOnly, forKey: "bcam.favOnly")
        store.set(keepOriginal, forKey: "bcam.keep")
    }

    func load() {
        func g(_ k: String, _ d: Int) -> Int { store.object(forKey: "bcam." + k) == nil ? d : store.integer(forKey: "bcam." + k) }
        mode = min(g("mode", 0), Self.modes.count - 1)
        evIdx = min(g("ev", 9), Self.evValues.count - 1)
        shIdx = g("sh", 0); isoIdx = g("iso", 0)
        wbIdx = min(g("wb", 0), Self.wbValues.count - 1)
        lookIdx = g("look", 1)
        ratioIdx = min(g("ratio", 0), Self.ratios.count - 1)
        fileIdx = min(g("file", 0), Self.files.count - 1)
        mpIdx = g("mp", 99); mpWant = UserDefaults.standard.object(forKey: "bcam.mpWant") as? Int ?? 24; gridIdx = min(g("grid", 1), Self.grids.count - 1)
        lensIdx = g("lens2", -1); shots = g("shots", 0)
        loadGrip()
        if store.object(forKey: "bcam.flip") != nil { flipFront = store.bool(forKey: "bcam.flip") }
        wmStyle = max(0, min(WatermarkStyle.allCases.count - 1, g("wm", 0)))
        fxIdx = max(0, min(Self.fxNames.count - 1, g("fx", 0))); flashIdx = max(0, min(2, g("flash", 0)))
        vresIdx = max(0, min(1, g("vres", 0))); fpsIdx = max(0, min(2, g("fps", 1)))
        videoMode = store.bool(forKey: "bcam.video")
        if store.bool(forKey: "bcam.was3D"), let m = store.array(forKey: "bcam.ratioMem") as? [Int], let r = m.first {   // the app opens in PHOTO, not 3D
            ratioIdx = max(0, min(Self.ratios.count - 1, r))
        }
        favOnly = store.bool(forKey: "bcam.favOnly")
        favLooks = Set(store.stringArray(forKey: "bcam.favLooks") ?? [])
        if !store.bool(forKey: "bcam.v6") { shIdx = 0; isoIdx = 0; wbIdx = 0; store.set(true, forKey: "bcam.v6") }
        wbIdx = max(0, min(wbIdx, Self.wbValues.count - 1))
        let sv = store.double(forKey: "bcam.shVal"), iv = store.float(forKey: "bcam.isoVal")
        expSnap = (shIdx > 0 && sv > 0 ? sv : nil, isoIdx > 0 && iv > 0 ? iv : nil, Self.evValues[evIdx], Self.wbValues[wbIdx])
        if store.object(forKey: "bcam.keep") != nil { keepOriginal = store.bool(forKey: "bcam.keep") }
    }
}

// MARK: - frames
extension CameraModel: AVCaptureVideoDataOutputSampleBufferDelegate, AVCaptureAudioDataOutputSampleBufferDelegate {
    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        if output === audioOut {
            let ch = connection.audioChannels
            if let a = ch.first {
                Meter.shared.audioL = a.averagePowerLevel
                Meter.shared.audioR = ch.count > 1 ? ch[1].averagePowerLevel : a.averagePowerLevel
                Meter.shared.channels = ch.count
            }
            appendAudio(sampleBuffer); return
        }
        guard let pb = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        var img = CIImage(cvPixelBuffer: pb)
        if mistLevel > 0 { img = Mist.apply(img, level: mistLevel) }
        if let f = previewFilter {
            f.setValue(img, forKey: kCIInputImageKey)
            img = f.outputImage ?? img
        }
        if fxLevel > 0 {
            let rec = writerState == 1 || writerState == 2
            let a = rec ? (recordAngle.isFinite ? Int(recordAngle.rounded()) : 0) : (renderer.turn ? 90 : 0)
            img = Self.applyFX(img, level: fxLevel, angle: a)
        }
        renderer.image = img
        if writerState == 1 || writerState == 2 { appendVideo(img, sampleBuffer) }
        frameCount += 1
        if frameCount % 3 == 0 { computeHistogram(img) }
    }

    func computeHistogram(_ img: CIImage) {
        let w = 64, h = 36
        let e = img.extent
        let small = img.transformed(by: CGAffineTransform(translationX: -e.minX, y: -e.minY))
            .transformed(by: CGAffineTransform(scaleX: CGFloat(w) / e.width, y: CGFloat(h) / e.height))
        var buf = [UInt8](repeating: 0, count: w * h * 4)
        ciContext.render(small, toBitmap: &buf, rowBytes: w * 4,
                         bounds: CGRect(x: 0, y: 0, width: w, height: h),
                         format: .RGBA8, colorSpace: CGColorSpaceCreateDeviceRGB())
        var bins = [Float](repeating: 0, count: 64)
        var i = 0
        while i < buf.count {
            let l = 0.2126 * Float(buf[i]) + 0.7152 * Float(buf[i + 1]) + 0.0722 * Float(buf[i + 2])
            bins[min(63, Int(l / 256 * 64))] += 1
            i += 4
        }
        var sm = bins
        for k in 0..<64 {
            let a = bins[max(0, k - 1)], b = bins[min(63, k + 1)]
            sm[k] = a * 0.25 + bins[k] * 0.5 + b * 0.25
        }
        let m = max(sm.max() ?? 1, 1)
        let norm = sm.map { ($0 / m).squareRoot() }
        DispatchQueue.main.async { self.hist = norm }
    }
}

// MARK: - photos
extension CameraModel: AVCapturePhotoCaptureDelegate {
    func photoOutput(_ output: AVCapturePhotoOutput, willCapturePhotoFor resolvedSettings: AVCaptureResolvedPhotoSettings) {
        DispatchQueue.main.async { self.flashTick += 1 }
    }

    func photoOutput(_ output: AVCapturePhotoOutput, didFinishProcessingPhoto photo: AVCapturePhoto, error: Error?) {
        let id = photo.resolvedSettings.uniqueID
        let part = photo.fileDataRepresentation()
        let job = sessionQ.sync { () -> ShotJob? in
            guard let j = jobs[id] else { return nil }
            if j.raw > 0 {                                                        // RAW + HEIF: kept until the capture ends
                var p = rawParts[id] ?? (nil, nil)
                if error == nil { if photo.isRawPhoto { p.raw = part } else { p.main = part } }
                else { let m = error?.localizedDescription ?? ""; DispatchQueue.main.async { self.say("RAW ERROR " + m.uppercased(), 4) } }
                rawParts[id] = p
                return nil
            }
            if j.stereo { if error == nil { stereoPart(photo, j) }; return nil }      // comes twice: once per lens
            if j.trio { return error == nil ? trioPart(photo, j) : nil }                // three photos for one press
            jobs[id] = nil
            return j
        }
        guard error == nil, let data = part, let job = job else { return }
        processQ.async { self.process(data, job: job) }
    }

    func photoOutput(_ output: AVCapturePhotoOutput, didFinishCaptureFor resolvedSettings: AVCaptureResolvedPhotoSettings, error: Error?) {
        let id = resolvedSettings.uniqueID
        sessionQ.async { if self.jobs[id]?.trio == true { self.trioCaptured(id) } }
        sessionQ.async { if let j = self.jobs[id], j.stereo { self.finishStereo(id, j) } }        // only one lens (or none) delivered
        sessionQ.async {
            guard let j = self.jobs[id], j.raw > 0 else { return }
            self.jobs[id] = nil
            let p = self.rawParts.removeValue(forKey: id)
            if let main = p?.main { self.processQ.async { self.process(main, job: j, raw: p?.raw) } }
            else if let r = p?.raw { self.processQ.async { self.saveRawOnly(r, job: j) } }               // RAW alone (or the HEIF failed)
            else { DispatchQueue.main.async { self.say("NOT SAVED · TRY HEIF", 3) } }
        }
    }
}
