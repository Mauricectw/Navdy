import Foundation

// Hand-written subset of the Navdy protocol (full schema: Proto/navdy.proto, regenerated from the
// HUD firmware's Wire classes). Field numbers below are taken from that schema.

/// NavdyEvent.MessageType. A payload of type T is carried in NavdyEvent field number T + 100.
public enum MessageType: Int32 {
    case coordinate = 1
    case speechRequest = 23
    case voiceAssistRequest = 29
    case voiceAssistResponse = 54
    case inputPreferencesRequest = 75
    case inputPreferencesUpdate = 76
    case phoneBatteryStatus = 77
    case obdStatusRequest = 80
    case obdStatusResponse = 81
    case cancelSpeechRequest = 109
    case speechRequestStatus = 114
    case dashboardPreferences = 125
    case navigationManeuverEvent = 8
    case navigationRouteRequest = 9
    case navigationRouteResponse = 10
    case navigationSessionRequest = 11
    case navigationSessionResponse = 12
    case navigationSessionStatusEvent = 13
    case showScreen = 15
    case connectionStateChange = 22
    case deviceInfo = 27
    case dateTimeConfiguration = 35
    case fileTransferResponse = 36
    case fileTransferRequest = 37
    case fileTransferData = 38
    case fileTransferStatus = 39
    case driverProfilePreferencesRequest = 50
    case driverProfilePreferencesUpdate = 51
    case navigationPreferencesRequest = 58
    case dialSimulationEvent = 60
    case navigationPreferencesUpdate = 59
    case favoriteDestinationsRequest = 66
    case favoriteDestinationsUpdate = 67
    case recommendedDestinationsRequest = 68
    case recommendedDestinationsUpdate = 69
    case ping = 40
    case transmitLocation = 52
    case disconnectRequest = 53
    case getNavigationSessionState = 55
    case navigationRouteStatus = 88
    case tripUpdate = 82
    /// Missing from the reconstructed enum; NavdyEvent payload field 229 = type 129.
    case accelerateShutdown = 129
    case tripUpdateAck = 83
    case navigationRouteCancelRequest = 89
    case glanceEvent = 107

    public var payloadField: Int { Int(rawValue) + 100 }
}

/// navdy.NavigationPkg.NavigationSessionState
public enum NavigationSessionState: Int32 {
    case engineNotReady = 1, locationServicesNotReady = 2, stopped = 3, started = 4, paused = 5
    case error = 6, rerouted = 7, engineReady = 8, arrived = 9
}

/// navdy.RequestStatus
public enum RequestStatus: Int32 {
    case success = 1, notReady = 2, noLocationService = 3, serviceError = 4, invalidRequest = 5
    case invalidState = 6, unknownError = 7, versionIsCurrent = 8, notAvailable = 9
    case alreadyInProgress = 10, cancelled = 11
}

/// navdy.NavigationPkg.NavigationTurn
public enum NavigationTurn: Int32 {
    case start = 1, easyLeft, easyRight, end, keepLeft, keepRight, left, outOfRoute, right
    case sharpLeft, sharpRight, straight, uturnLeft, uturnRight
    case roundaboutSE, roundaboutE, roundaboutNE, roundaboutN, roundaboutNW, roundaboutW
    case roundaboutSW, roundaboutS, ferry, stateBoundary, followRoute, exitRight, exitLeft
    case motorway, exitRoundabout, unknown, mergeLeft, mergeRight
}

// MARK: - Messages

public struct Coordinate: ProtoEncodable, ProtoDecodable, Equatable {
    public var latitude: Double
    public var longitude: Double
    public init(latitude: Double, longitude: Double) {
        self.latitude = latitude; self.longitude = longitude
    }
    public func encode(to w: inout ProtoWriter) {
        w.double(1, latitude)
        w.double(2, longitude)
    }
    public init(serialized: Data) throws {
        var lat: Double?, lon: Double?
        for f in try ProtoReader.fields(serialized) {
            switch f.number {
            case 1: lat = f.value.double
            case 2: lon = f.value.double
            default: break
            }
        }
        guard let lat, let lon else { throw ProtoError("Coordinate missing lat/lon") }
        latitude = lat; longitude = lon
    }
}

/// navdy.LocationPkg.Coordinate as a full GPS fix — the phone's position, sent to the HUD
/// (MessageType 1) while the HUD has no GPS fix of its own or asks for it with TransmitLocation.
public struct LocationFixMessage: ProtoEncodable {
    public var latitude: Double
    public var longitude: Double
    public var accuracy: Float?
    public var altitude: Double?
    public var bearing: Float?
    public var speed: Float?
    /// Unix time in milliseconds.
    public var timestamp: Int64?
    public var provider: String?

    public init(latitude: Double, longitude: Double, accuracy: Float? = nil, altitude: Double? = nil,
                bearing: Float? = nil, speed: Float? = nil, timestamp: Int64? = nil, provider: String? = "gps") {
        self.latitude = latitude; self.longitude = longitude; self.accuracy = accuracy; self.altitude = altitude
        self.bearing = bearing; self.speed = speed; self.timestamp = timestamp; self.provider = provider
    }

    public func encode(to w: inout ProtoWriter) {
        w.double(1, latitude)
        w.double(2, longitude)
        if let accuracy { w.float(3, accuracy) }
        if let altitude { w.double(4, altitude) }
        if let bearing { w.float(5, bearing) }
        if let speed { w.float(6, speed) }
        if let timestamp { w.int64(7, timestamp) }
        w.string(8, provider)
    }
}

/// navdy.SettingsPkg.DateTimeConfiguration — sets the HUD clock (it has no network time of its own).
/// `timezone` is a tz database id such as "Asia/Taipei", as Java's TimeZone expects.
public struct DateTimeConfiguration: ProtoEncodable {
    public enum Clock: Int32 { case hour24 = 1, hour12 = 2 }
    /// Unix time in milliseconds.
    public var timestamp: Int64
    public var timezone: String
    public var format: Clock?

    public init(timestamp: Int64, timezone: String, format: Clock? = nil) {
        self.timestamp = timestamp; self.timezone = timezone; self.format = format
    }

    public static func now(timeZone: TimeZone = .current, use24Hour: Bool = true) -> DateTimeConfiguration {
        DateTimeConfiguration(timestamp: Int64(Date().timeIntervalSince1970 * 1000),
                              timezone: timeZone.identifier, format: use24Hour ? .hour24 : .hour12)
    }

    public func encode(to w: inout ProtoWriter) {
        w.int64(1, timestamp)
        w.string(2, timezone)
        if let format { w.int32(3, format.rawValue) }
    }
}

// MARK: - Power

/// navdy.HudcontrolPkg.AccelerateShutdown — tells the HUD the driver has left (the original app sent
/// it when the phone detected walking or lost the car's Bluetooth), so it powers down now instead of
/// waiting for its own engine-off detection.
public struct AccelerateShutdown: ProtoEncodable {
    public enum Reason: Int32 { case unknown = 1, hfpDisconnect = 2, walking = 3 }
    public var reason: Reason
    public init(_ reason: Reason) { self.reason = reason }
    public func encode(to w: inout ProtoWriter) { w.int32(1, reason.rawValue) }
}

// MARK: - Remote control (virtual Navdy Dial)

/// navdy.InputPkg.DialSimulationEvent — the HUD turns it into the same key events as the real dial
/// (DialSimulatorMessagesHandler: left/right = arrow keys, click = enter, long click = long enter).
public struct DialSimulationEvent: ProtoEncodable {
    public enum Action: Int32 { case click = 1, longClick = 2, leftTurn = 3, rightTurn = 4 }
    public var action: Action
    public init(_ action: Action) { self.action = action }
    public func encode(to w: inout ProtoWriter) { w.int32(1, action.rawValue) }
}

/// navdy.UiPkg.ShowScreen — jump the HUD to a screen.
public struct ShowScreen: ProtoEncodable {
    public enum Screen: Int32 {
        case dashboard = 1, turnByTurn = 2, hybridMap = 3, mediaBrowser = 4, menu = 5, notification = 6
        case music = 8, voiceControl = 9, recentCalls = 10, back = 11, contextMenu = 12, options = 14
        case places = 15, favoriteContacts = 18, favoritePlaces = 19, brightness = 20, recommendedPlaces = 21
        case dialPairing = 26, settings = 27, autoBrightness = 28, home = 32, systemInfo = 40, mainMenu = 41
        case destinationPicker = 42, musicDetails = 43
    }
    public var screen: Screen
    public init(_ screen: Screen) { self.screen = screen }
    public func encode(to w: inout ProtoWriter) { w.int32(1, screen.rawValue) }
}

// MARK: - Preferences / destinations sync
//
// The HUD asks for each data set at connect with its cached serial_number. The phone answers with an
// *Update: REQUEST_VERSION_IS_CURRENT when the serial matches, otherwise REQUEST_SUCCESS with the data
// and the phone's serial. The phone may also push an *Update on its own when the data changes.

/// Any of the *Request messages that carry only `optional int64 serial_number = 1`.
public struct SerialRequest: ProtoDecodable {
    public var serialNumber: Int64?
    public init(serialized: Data) throws {
        for f in try ProtoReader.fields(serialized) where f.number == 1 { serialNumber = f.value.int64 }
    }
}

/// navdy.DestinationPkg.Destination
public struct DestinationEntry: ProtoEncodable {
    public enum FavoriteType: Int32 { case none = 0, home = 1, work = 2, contact = 3, custom = 10 }
    public enum SuggestionType: Int32 { case none = 0, calendar = 1, recent = 2 }

    public var position: Coordinate
    public var fullAddress: String
    public var title: String
    public var subtitle: String
    public var favoriteType: FavoriteType
    public var identifier: String
    public var suggestionType: SuggestionType?
    public var isRecommendation: Bool?
    /// Unix time in milliseconds.
    public var lastNavigatedTo: Int64?

    public init(position: Coordinate, fullAddress: String, title: String, subtitle: String,
                favoriteType: FavoriteType, identifier: String, suggestionType: SuggestionType? = nil,
                isRecommendation: Bool? = nil, lastNavigatedTo: Int64? = nil) {
        self.position = position; self.fullAddress = fullAddress; self.title = title; self.subtitle = subtitle
        self.favoriteType = favoriteType; self.identifier = identifier; self.suggestionType = suggestionType
        self.isRecommendation = isRecommendation; self.lastNavigatedTo = lastNavigatedTo
    }

    public func encode(to w: inout ProtoWriter) {
        w.message(1, position)
        w.message(2, position)
        w.string(3, fullAddress)
        w.string(4, title)
        w.string(5, subtitle)
        w.int32(7, favoriteType.rawValue)
        w.string(8, identifier)
        if let suggestionType { w.int32(9, suggestionType.rawValue) }
        w.bool(10, isRecommendation)
        if let lastNavigatedTo { w.int64(11, lastNavigatedTo) }
    }
}

/// FavoriteDestinationsUpdate / RecommendedDestinationsUpdate (same layout).
public struct DestinationsUpdate: ProtoEncodable {
    public var status: RequestStatus
    public var serialNumber: Int64
    public var destinations: [DestinationEntry]
    public init(status: RequestStatus, serialNumber: Int64, destinations: [DestinationEntry] = []) {
        self.status = status; self.serialNumber = serialNumber; self.destinations = destinations
    }
    public func encode(to w: inout ProtoWriter) {
        w.int32(1, status.rawValue)
        w.int64(3, serialNumber)
        for d in destinations { w.message(4, d) }
    }
}

/// navdy.PreferencesPkg.DriverProfilePreferences (the fields this app manages).
public struct DriverProfilePreferences: ProtoEncodable {
    public enum UnitSystem: Int32 { case metric = 0, imperial = 1 }
    public enum DisplayFormat: Int32 { case normal = 0, compact = 1 }
    public enum DialLongPressAction: Int32 { case voiceAssistant = 0, placeSearch = 1 }

    public var serialNumber: Int64
    public var driverName: String?
    public var deviceName: String?
    public var carMake: String?
    public var carModel: String?
    public var carYear: String?
    public var autoOnEnabled: Bool?
    public var displayFormat: DisplayFormat?
    /// Java locale, e.g. "zh_TW", "en_US".
    public var locale: String?
    public var unitSystem: UnitSystem?
    public var dialLongPressAction: DialLongPressAction?

    public init(serialNumber: Int64) { self.serialNumber = serialNumber }

    public func encode(to w: inout ProtoWriter) {
        w.int64(1, serialNumber)
        w.string(2, driverName)
        w.string(3, deviceName)
        w.string(7, carMake)
        w.string(8, carModel)
        w.string(9, carYear)
        w.bool(10, autoOnEnabled)
        if let displayFormat { w.int32(11, displayFormat.rawValue) }
        w.string(12, locale)
        if let unitSystem { w.int32(13, unitSystem.rawValue) }
        if let dialLongPressAction { w.int32(18, dialLongPressAction.rawValue) }
    }
}

/// navdy.PreferencesPkg.NavigationPreferences
public struct NavigationPreferences: ProtoEncodable {
    public enum RerouteForTraffic: Int32 { case confirm = 0, automatic = 1, never = 2 }
    public enum RoutingType: Int32 { case fastest = 0, shortest = 1 }

    public var serialNumber: Int64
    public var rerouteForTraffic: RerouteForTraffic = .confirm
    public var routingType: RoutingType = .fastest
    public var spokenTurnByTurn = true
    public var spokenSpeedLimitWarnings = true
    public var showTrafficInOpenMap = true
    public var showTrafficWhileNavigating = true
    public var allowHighways = true
    public var allowTollRoads = true
    public var allowFerries = true
    public var allowTunnels = true
    public var allowUnpavedRoads = true
    public var allowAutoTrains = true
    public var allowHOVLanes = true
    public var spokenCameraWarnings = false
    public var phoneticTurnByTurn = false

    public init(serialNumber: Int64) { self.serialNumber = serialNumber }

    public func encode(to w: inout ProtoWriter) {
        w.int64(1, serialNumber)
        w.int32(2, rerouteForTraffic.rawValue)
        w.int32(3, routingType.rawValue)
        w.bool(4, spokenTurnByTurn)
        w.bool(5, spokenSpeedLimitWarnings)
        w.bool(6, showTrafficInOpenMap)
        w.bool(7, showTrafficWhileNavigating)
        w.bool(8, allowHighways)
        w.bool(9, allowTollRoads)
        w.bool(10, allowFerries)
        w.bool(11, allowTunnels)
        w.bool(12, allowUnpavedRoads)
        w.bool(13, allowAutoTrains)
        w.bool(14, allowHOVLanes)
        w.bool(15, spokenCameraWarnings)
        w.bool(16, phoneticTurnByTurn)
    }
}

/// DriverProfilePreferencesUpdate / NavigationPreferencesUpdate (field 4 = the preferences, when sent).
public struct PreferencesUpdate<P: ProtoEncodable>: ProtoEncodable {
    public var status: RequestStatus
    public var serialNumber: Int64
    public var preferences: P?
    public init(status: RequestStatus, serialNumber: Int64, preferences: P? = nil) {
        self.status = status; self.serialNumber = serialNumber; self.preferences = preferences
    }
    public func encode(to w: inout ProtoWriter) {
        w.int32(1, status.rawValue)
        w.int64(3, serialNumber)
        w.message(4, preferences)
    }
}

/// navdy.LocationPkg.TransmitLocation — the HUD asking the phone to start/stop sending its position.
public struct TransmitLocation: ProtoDecodable {
    public var sendLocation: Bool?
    public init(serialized: Data) throws {
        for f in try ProtoReader.fields(serialized) where f.number == 1 { sendLocation = f.value.bool }
    }
}

/// navdy.TripUpdate — sent by the HUD about once a second while its own GPS has a fix.
public struct TripUpdate: ProtoDecodable {
    public var tripNumber: Int64 = 0
    public var sequenceNumber: Int32 = 0
    public var currentPosition: Coordinate?
    public var gpsSpeed: Float?
    public var horizontalAccuracy: Float?

    public init(serialized: Data) throws {
        for f in try ProtoReader.fields(serialized) {
            switch f.number {
            case 1: tripNumber = f.value.int64 ?? 0
            case 2: sequenceNumber = f.value.int32 ?? 0
            case 5: currentPosition = try f.value.data.map(Coordinate.init(serialized:))
            case 8: gpsSpeed = f.value.float
            case 21: horizontalAccuracy = f.value.float
            default: break
            }
        }
    }
}

/// navdy.LocationPkg.TripUpdateAck
public struct TripUpdateAck: ProtoEncodable {
    public var tripNumber: Int64
    public var sequenceNumber: Int32
    public init(tripNumber: Int64, sequenceNumber: Int32) {
        self.tripNumber = tripNumber; self.sequenceNumber = sequenceNumber
    }
    public func encode(to w: inout ProtoWriter) {
        w.int64(1, tripNumber)
        w.int32(2, sequenceNumber)
    }
}

/// navdy.DeviceInfo — sent by both sides right after the link opens.
public struct DeviceInfo: ProtoEncodable, ProtoDecodable {
    public static let platformIOS: Int32 = 1
    public static let platformAndroid: Int32 = 2

    public var deviceId = ""
    public var clientVersion = ""
    public var protocolVersion = "1.0"
    public var deviceName = ""
    public var systemVersion = ""
    public var model = ""
    public var deviceUuid = ""
    public var platform: Int32?
    public var deviceMake: String?

    public init() {}

    public func encode(to w: inout ProtoWriter) {
        w.string(1, deviceId)
        w.string(2, clientVersion)
        w.string(3, protocolVersion)
        w.string(4, deviceName)
        w.string(5, systemVersion)
        w.string(6, model)
        w.string(7, deviceUuid)
        w.int32(10, platform)
        w.string(12, deviceMake)
    }

    public init(serialized: Data) throws {
        for f in try ProtoReader.fields(serialized) {
            switch f.number {
            case 1: deviceId = f.value.string ?? ""
            case 2: clientVersion = f.value.string ?? ""
            case 3: protocolVersion = f.value.string ?? ""
            case 4: deviceName = f.value.string ?? ""
            case 5: systemVersion = f.value.string ?? ""
            case 6: model = f.value.string ?? ""
            case 7: deviceUuid = f.value.string ?? ""
            case 10: platform = f.value.int32
            case 12: deviceMake = f.value.string
            default: break
            }
        }
    }
}

public struct NavigationRouteRequest: ProtoEncodable {
    public var destination: Coordinate
    public var label: String?
    public var streetAddress: String?
    /// When true the HUD starts navigating on the first route it calculates (HereRouteManager).
    public var autoNavigate: Bool?
    public var requestId: String?
    public var destinationDisplay: Coordinate?

    public init(destination: Coordinate, label: String? = nil, streetAddress: String? = nil,
                autoNavigate: Bool? = true, requestId: String? = nil, destinationDisplay: Coordinate? = nil) {
        self.destination = destination; self.label = label; self.streetAddress = streetAddress
        self.autoNavigate = autoNavigate; self.requestId = requestId; self.destinationDisplay = destinationDisplay
    }

    public func encode(to w: inout ProtoWriter) {
        w.message(1, destination)
        w.string(2, label)
        w.string(4, streetAddress)
        w.bool(6, autoNavigate)
        w.string(11, requestId)
        w.message(12, destinationDisplay)
    }
}

public struct NavigationSessionRequest: ProtoEncodable {
    public var newState: NavigationSessionState
    public var label: String?
    public var routeId: String?
    public init(newState: NavigationSessionState, label: String? = nil, routeId: String? = nil) {
        self.newState = newState; self.label = label; self.routeId = routeId
    }
    public func encode(to w: inout ProtoWriter) {
        w.int32(1, newState.rawValue)
        w.string(2, label)
        w.string(3, routeId)
    }
}

public struct NavigationRouteCancelRequest: ProtoEncodable {
    public var handle: String?
    public init(handle: String? = nil) { self.handle = handle }
    public func encode(to w: inout ProtoWriter) { w.string(1, handle) }
}

public struct EmptyMessage: ProtoEncodable {
    public init() {}
    public func encode(to w: inout ProtoWriter) {}
}

public struct NavigationRouteResult: ProtoDecodable {
    public var routeId = ""
    public var label: String?
    public var lengthMeters: UInt32 = 0
    public var durationSeconds: UInt32 = 0
    public var durationTrafficSeconds: UInt32?
    public var via: String?
    public var address: String?

    public init(serialized: Data) throws {
        for f in try ProtoReader.fields(serialized) {
            switch f.number {
            case 1: routeId = f.value.string ?? ""
            case 2: label = f.value.string
            case 4: lengthMeters = f.value.uint32 ?? 0
            case 5: durationSeconds = f.value.uint32 ?? 0
            case 6: durationTrafficSeconds = f.value.uint32
            case 8: via = f.value.string
            case 9: address = f.value.string
            default: break
            }
        }
    }
}

public struct NavigationRouteResponse: ProtoDecodable {
    public var statusRaw: Int32 = 0
    public var status: RequestStatus? { RequestStatus(rawValue: statusRaw) }
    public var statusDetail: String?
    public var destination: Coordinate?
    public var label: String?
    public var results: [NavigationRouteResult] = []
    public var requestId: String?

    public init(serialized: Data) throws {
        for f in try ProtoReader.fields(serialized) {
            switch f.number {
            case 1: statusRaw = f.value.int32 ?? 0
            case 2: statusDetail = f.value.string
            case 3: destination = try f.value.data.map(Coordinate.init(serialized:))
            case 4: label = f.value.string
            case 5: if let d = f.value.data { results.append(try NavigationRouteResult(serialized: d)) }
            case 7: requestId = f.value.string
            default: break
            }
        }
    }
}

public struct NavigationManeuverEvent: ProtoDecodable {
    public var currentRoad = ""
    public var pendingTurnRaw: Int32 = 0
    public var pendingTurn: NavigationTurn? { NavigationTurn(rawValue: pendingTurnRaw) }
    public var distanceToPendingTurn = ""
    public var pendingStreet = ""
    public var eta = ""
    public var speed = ""
    public var navigationStateRaw: Int32?
    public var navigationState: NavigationSessionState? { navigationStateRaw.flatMap(NavigationSessionState.init(rawValue:)) }
    public var etaUtcTime: Int64?

    public init(serialized: Data) throws {
        for f in try ProtoReader.fields(serialized) {
            switch f.number {
            case 1: currentRoad = f.value.string ?? ""
            case 2: pendingTurnRaw = f.value.int32 ?? 0
            case 3: distanceToPendingTurn = f.value.string ?? ""
            case 4: pendingStreet = f.value.string ?? ""
            case 5: eta = f.value.string ?? ""
            case 6: speed = f.value.string ?? ""
            case 7: navigationStateRaw = f.value.int32
            case 8: etaUtcTime = f.value.int64
            default: break
            }
        }
    }
}

public struct NavigationSessionStatusEvent: ProtoDecodable {
    public var sessionStateRaw: Int32 = 0
    public var sessionState: NavigationSessionState? { NavigationSessionState(rawValue: sessionStateRaw) }
    public var label: String?
    public var routeId: String?
    public var route: NavigationRouteResult?

    public init(serialized: Data) throws {
        for f in try ProtoReader.fields(serialized) {
            switch f.number {
            case 1: sessionStateRaw = f.value.int32 ?? 0
            case 2: label = f.value.string
            case 3: routeId = f.value.string
            case 4: route = try f.value.data.map(NavigationRouteResult.init(serialized:))
            default: break
            }
        }
    }
}

public struct NavigationSessionResponse: ProtoDecodable {
    public var statusRaw: Int32 = 0
    public var status: RequestStatus? { RequestStatus(rawValue: statusRaw) }
    public var statusDetail: String?
    public var pendingSessionStateRaw: Int32?
    public var routeId: String?

    public init(serialized: Data) throws {
        for f in try ProtoReader.fields(serialized) {
            switch f.number {
            case 1: statusRaw = f.value.int32 ?? 0
            case 2: statusDetail = f.value.string
            case 3: pendingSessionStateRaw = f.value.int32
            case 4: routeId = f.value.string
            default: break
            }
        }
    }
}

public struct NavigationRouteStatus: ProtoDecodable {
    public var handle: String?
    public var progress: Int32?
    public var requestId: String?
    public init(serialized: Data) throws {
        for f in try ProtoReader.fields(serialized) {
            switch f.number {
            case 1: handle = f.value.string
            case 2: progress = f.value.int32
            case 3: requestId = f.value.string
            default: break
            }
        }
    }
}

// MARK: - Glances (HUD notifications)

/// navdy.GlancesPkg.KeyValue
public struct GlanceKeyValue: ProtoEncodable, Equatable {
    public var key: String
    public var value: String
    public init(_ key: String, _ value: String) { self.key = key; self.value = value }
    public func encode(to w: inout ProtoWriter) {
        w.string(1, key)
        w.string(2, value)
    }
}

/// navdy.GlancesPkg.GlanceEvent — shows a notification card on the HUD.
///
/// For `.generic` the firmware (GlanceHandler / GlanceHelper) reads:
///   GENERIC_TITLE   : first line = title, second line (after "\n") = subtitle
///   GENERIC_MESSAGE : body text, must not be empty or the glance is dropped
/// `id` and `provider` must be non-empty; an unknown provider maps to GlanceApp.GENERIC.
public struct GlanceEvent: ProtoEncodable {
    public enum GlanceType: Int32 {
        case calendar = 0, email = 1, message = 2, social = 3, generic = 4, fuel = 5
    }
    public static let genericTitle = "GENERIC_TITLE"
    public static let genericMessage = "GENERIC_MESSAGE"
    public static let genericMainIcon = "GENERIC_MAIN_ICON"
    public static let genericSideIcon = "GENERIC_SIDE_ICON"

    public var glanceType: GlanceType
    public var provider: String
    public var id: String
    public var postTime: Int64?
    public var glanceData: [GlanceKeyValue]
    public var language: String?

    public init(glanceType: GlanceType, provider: String, id: String, postTime: Int64? = nil,
                glanceData: [GlanceKeyValue], language: String? = nil) {
        self.glanceType = glanceType; self.provider = provider; self.id = id
        self.postTime = postTime; self.glanceData = glanceData; self.language = language
    }

    /// A generic glance: `title` and optional `subtitle` on top, `message` as the body.
    public static func generic(provider: String, id: String, title: String, subtitle: String? = nil,
                               message: String, postTime: Int64? = nil) -> GlanceEvent {
        let t = subtitle.map { "\(title)\n\($0)" } ?? title
        return GlanceEvent(glanceType: .generic, provider: provider, id: id, postTime: postTime,
                           glanceData: [GlanceKeyValue(genericTitle, t), GlanceKeyValue(genericMessage, message)])
    }

    public func encode(to w: inout ProtoWriter) {
        w.int32(1, glanceType.rawValue)
        w.string(2, provider)
        w.string(3, id)
        if let postTime { w.int64(4, postTime) }
        for kv in glanceData { w.message(5, kv) }
        w.string(7, language)
    }
}

// MARK: - Speech (the HUD's spoken turn-by-turn, reroute and warning prompts)
//
// The HUD has no speaker: it sends SpeechRequest and the phone speaks it (HereNavigationManager [CB-TTS]).

public struct SpeechRequest: ProtoDecodable {
    public enum Category: Int32 {
        case turnByTurn = 1, reroute = 2, speedWarning = 3, gpsConnectivity = 4, messageReadOut = 5
        case welcomeMessage = 6, notification = 7, cameraWarning = 8, driveBehavior = 9
    }
    public var words = ""
    public var categoryRaw: Int32?
    public var category: Category? { categoryRaw.flatMap(Category.init(rawValue:)) }
    public var id: String?
    public var sendStatus = false
    public var language: String?
    public init(serialized: Data) throws {
        for f in try ProtoReader.fields(serialized) {
            switch f.number {
            case 1: words = f.value.string ?? ""
            case 2: categoryRaw = f.value.int32
            case 3: id = f.value.string
            case 4: sendStatus = f.value.bool ?? false
            case 5: language = f.value.string
            default: break
            }
        }
    }
}

public struct SpeechRequestStatus: ProtoEncodable {
    public enum Status: Int32 { case starting = 1, stopped = 2 }
    public var id: String?
    public var status: Status
    public init(id: String?, status: Status) { self.id = id; self.status = status }
    public func encode(to w: inout ProtoWriter) {
        w.string(1, id)
        w.int32(2, status.rawValue)
    }
}

/// navdy.AudioPkg.VoiceAssistResponse — answer to the dial long-press asking for Siri / voice search.
public struct VoiceAssistResponse: ProtoEncodable {
    public enum State: Int32 { case available = 0, notAvailable = 1, listening = 2, stopped = 3 }
    public var state: State
    public init(_ state: State) { self.state = state }
    public func encode(to w: inout ProtoWriter) { w.int32(1, state.rawValue) }
}

// MARK: - Phone status / HUD look

/// navdy.CallcontrolPkg.PhoneBatteryStatus — phone battery icon in the HUD's system tray.
public struct PhoneBatteryStatus: ProtoEncodable {
    public enum Status: Int32 { case ok = 1, low = 2, extremelyLow = 3 }
    public var status: Status
    public var level: Int32?
    public var charging: Bool?
    public init(status: Status, level: Int32?, charging: Bool?) { self.status = status; self.level = level; self.charging = charging }
    public func encode(to w: inout ProtoWriter) {
        w.int32(1, status.rawValue)
        w.int32(2, level)
        w.bool(3, charging)
    }
}

/// navdy.PreferencesPkg.InputPreferences — hand-gesture control (IR camera) and dial sensitivity.
public struct InputPreferences: ProtoEncodable {
    public enum DialSensitivity: Int32 { case standard = 0, low = 1 }
    public var serialNumber: Int64
    public var useGestures: Bool?
    public var dialSensitivity: DialSensitivity?
    public init(serialNumber: Int64, useGestures: Bool? = nil, dialSensitivity: DialSensitivity? = nil) {
        self.serialNumber = serialNumber; self.useGestures = useGestures; self.dialSensitivity = dialSensitivity
    }
    public func encode(to w: inout ProtoWriter) {
        w.int64(1, serialNumber)
        w.bool(2, useGestures)
        w.int32(3, dialSensitivity?.rawValue)
    }
}

/// navdy.PreferencesPkg.DashboardPreferences — what the dashboard's centre gauge shows (SmartDashView).
public struct DashboardPreferences: ProtoEncodable {
    public enum MiddleGauge: Int32 { case speedometer = 1, tachometer = 2 }
    public var middleGauge: MiddleGauge
    public init(middleGauge: MiddleGauge) { self.middleGauge = middleGauge }
    public func encode(to w: inout ProtoWriter) { w.int32(1, middleGauge.rawValue) }
}

/// navdy.ObdPkg.ObdStatusResponse
public struct ObdStatusResponse: ProtoDecodable {
    public var statusRaw: Int32 = 0
    public var isConnected = false
    public var vin: String?
    public var speed: Int32?
    public init(serialized: Data) throws {
        for f in try ProtoReader.fields(serialized) {
            switch f.number {
            case 1: statusRaw = f.value.int32 ?? 0
            case 2: isConnected = f.value.bool ?? false
            case 3: vin = f.value.string
            case 4: speed = f.value.int32
            default: break
            }
        }
    }
}

// MARK: - File transfer (pulling the HUD's diagnostic log bundle)
//
// Phone sends FileTransferRequest{file_type = LOGS, supports_acks = true}. The HUD zips its logcat,
// environment info and a screenshot (PathManager.getFileToSend), answers FileTransferResponse, then sends
// FileTransferData chunks. With acks, each chunk waits for a FileTransferStatus from the phone.

public enum FileType: Int32 { case ota = 1, logs = 2, perfTest = 3 }

public struct FileTransferRequest: ProtoEncodable {
    public var fileType: FileType
    public var supportsAcks: Bool
    public init(fileType: FileType, supportsAcks: Bool = true) { self.fileType = fileType; self.supportsAcks = supportsAcks }
    public func encode(to w: inout ProtoWriter) {
        w.int32(1, fileType.rawValue)
        w.bool(8, supportsAcks)
    }
}

public struct FileTransferResponse: ProtoDecodable {
    public var transferId: Int32?
    public var success = false
    public var maxChunkSize: Int32?
    public var errorRaw: Int32?
    public var fileTypeRaw: Int32?
    public var destinationFileName: String?
    public var supportsAcks: Bool?
    public init(serialized: Data) throws {
        for f in try ProtoReader.fields(serialized) {
            switch f.number {
            case 1: transferId = f.value.int32
            case 4: success = f.value.bool ?? false
            case 5: maxChunkSize = f.value.int32
            case 6: errorRaw = f.value.int32
            case 7: fileTypeRaw = f.value.int32
            case 8: destinationFileName = f.value.string
            case 9: supportsAcks = f.value.bool
            default: break
            }
        }
    }
}

public struct FileTransferData: ProtoDecodable {
    public var transferId: Int32 = 0
    public var chunkIndex: Int32 = 0
    public var dataBytes = Data()
    public var lastChunk = false
    public init(serialized: Data) throws {
        for f in try ProtoReader.fields(serialized) {
            switch f.number {
            case 1: transferId = f.value.int32 ?? 0
            case 2: chunkIndex = f.value.int32 ?? 0
            case 3: dataBytes = f.value.data ?? Data()
            case 4: lastChunk = f.value.bool ?? false
            default: break
            }
        }
    }
}

public struct FileTransferStatus: ProtoEncodable {
    public var transferId: Int32
    public var success: Bool
    public var totalBytesTransferred: Int64
    public var chunkIndex: Int32
    public var transferComplete: Bool
    public init(transferId: Int32, success: Bool, totalBytesTransferred: Int64, chunkIndex: Int32, transferComplete: Bool) {
        self.transferId = transferId; self.success = success; self.totalBytesTransferred = totalBytesTransferred
        self.chunkIndex = chunkIndex; self.transferComplete = transferComplete
    }
    public func encode(to w: inout ProtoWriter) {
        w.int32(1, transferId)
        w.bool(2, success)
        w.int64(3, totalBytesTransferred)
        w.int32(5, chunkIndex)
        w.bool(6, transferComplete)
    }
}

// MARK: - Envelope

/// A decoded event from the HUD.
public enum HUDEvent {
    case deviceInfo(DeviceInfo)
    case ping
    case maneuver(NavigationManeuverEvent)
    case routeResponse(NavigationRouteResponse)
    case routeStatus(NavigationRouteStatus)
    case sessionStatus(NavigationSessionStatusEvent)
    case sessionResponse(NavigationSessionResponse)
    case disconnectRequest
    case transmitLocation(TransmitLocation)
    /// HUD asks for a data set; `type` says which (driver profile / navigation prefs / favorites / recents).
    case serialRequest(type: MessageType, SerialRequest)
    case tripUpdate(TripUpdate)
    case fileTransferResponse(FileTransferResponse)
    case fileTransferData(FileTransferData)
    case speech(SpeechRequest)
    case cancelSpeech(id: String?)
    case voiceAssistRequest
    case obdStatus(ObdStatusResponse)
    case other(type: Int32)
}

public enum NavdyEvent {
    /// Serializes NavdyEvent{ type = 2; <payload> = type + 100 }.
    public static func encode<M: ProtoEncodable>(_ type: MessageType, _ payload: M) -> Data {
        var w = ProtoWriter()
        w.int32(2, type.rawValue)
        w.message(type.payloadField, payload)
        return w.data
    }

    public static func decode(_ data: Data) throws -> HUDEvent {
        let fields = try ProtoReader.fields(data)
        guard let typeRaw = fields.first(where: { $0.number == 2 })?.value.int32 else {
            throw ProtoError("NavdyEvent without type")
        }
        guard let type = MessageType(rawValue: typeRaw) else { return .other(type: typeRaw) }
        let payload = fields.first(where: { $0.number == type.payloadField })?.value.data ?? Data()
        switch type {
        case .deviceInfo: return .deviceInfo(try DeviceInfo(serialized: payload))
        case .ping: return .ping
        case .navigationManeuverEvent: return .maneuver(try NavigationManeuverEvent(serialized: payload))
        case .navigationRouteResponse: return .routeResponse(try NavigationRouteResponse(serialized: payload))
        case .navigationRouteStatus: return .routeStatus(try NavigationRouteStatus(serialized: payload))
        case .navigationSessionStatusEvent: return .sessionStatus(try NavigationSessionStatusEvent(serialized: payload))
        case .navigationSessionResponse: return .sessionResponse(try NavigationSessionResponse(serialized: payload))
        case .disconnectRequest: return .disconnectRequest
        case .transmitLocation: return .transmitLocation(try TransmitLocation(serialized: payload))
        case .driverProfilePreferencesRequest, .navigationPreferencesRequest,
             .favoriteDestinationsRequest, .recommendedDestinationsRequest, .inputPreferencesRequest:
            return .serialRequest(type: type, try SerialRequest(serialized: payload))
        case .tripUpdate: return .tripUpdate(try TripUpdate(serialized: payload))
        case .fileTransferResponse: return .fileTransferResponse(try FileTransferResponse(serialized: payload))
        case .fileTransferData: return .fileTransferData(try FileTransferData(serialized: payload))
        case .speechRequest: return .speech(try SpeechRequest(serialized: payload))
        case .cancelSpeechRequest:
            let id = try ProtoReader.fields(payload).first(where: { $0.number == 1 })?.value.string
            return .cancelSpeech(id: id)
        case .voiceAssistRequest: return .voiceAssistRequest
        case .obdStatusResponse: return .obdStatus(try ObdStatusResponse(serialized: payload))
        default: return .other(type: typeRaw)
        }
    }
}
