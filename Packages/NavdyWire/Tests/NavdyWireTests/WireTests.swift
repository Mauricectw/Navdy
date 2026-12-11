import XCTest
@testable import NavdyWire

extension Data {
    init(hexString: String) {
        var d = Data()
        var i = hexString.startIndex
        while i < hexString.endIndex {
            let j = hexString.index(i, offsetBy: 2)
            d.append(UInt8(hexString[i..<j], radix: 16)!)
            i = j
        }
        self = d
    }
    var hex: String { map { String(format: "%02x", $0) }.joined() }
}

/// Every expected byte string comes from Google's protobuf runtime (Tools/gen_vectors.py),
/// so these tests prove the hand-written codec matches the firmware's schema on the wire.
final class EncodeTests: XCTestCase {
    func testDeviceInfo() {
        var di = DeviceInfo()
        di.deviceId = "AA-BB"; di.clientVersion = "0.1"; di.protocolVersion = "1.0"
        di.deviceName = "iPhone"; di.systemVersion = "27.0"; di.model = "iPhone"; di.deviceUuid = "U-1"
        di.platform = DeviceInfo.platformIOS; di.deviceMake = "Apple"
        XCTAssertEqual(NavdyEvent.encode(.deviceInfo, di).hex, Vectors.deviceInfoEvent.hex)
    }

    func testPing() {
        XCTAssertEqual(NavdyEvent.encode(.ping, EmptyMessage()).hex, Vectors.pingEvent.hex)
        XCTAssertEqual(Framing.frame(NavdyEvent.encode(.ping, EmptyMessage())).hex, Vectors.pingFramed.hex)
    }

    func testRouteRequest() {
        let c = Coordinate(latitude: 25.033964, longitude: 121.564468)
        let rr = NavigationRouteRequest(destination: c, label: "台北101", streetAddress: "信義路五段7號",
                                        autoNavigate: true, requestId: "r1", destinationDisplay: c)
        XCTAssertEqual(NavdyEvent.encode(.navigationRouteRequest, rr).hex, Vectors.routeRequestEvent.hex)
    }

    func testStopSession() {
        let req = NavigationSessionRequest(newState: .stopped)
        XCTAssertEqual(NavdyEvent.encode(.navigationSessionRequest, req).hex, Vectors.stopSessionEvent.hex)
    }

    /// Expected bytes from Google's protobuf runtime (navdy.proto, NavdyEvent type 107 / field 207).
    func testGenericGlance() {
        let g = GlanceEvent.generic(provider: "tw.navdy.community.speedcam", id: "cam-1",
                                    title: "測速照相 限速 60", subtitle: "前方 500 公尺",
                                    message: "中山路1段560號前北上", postTime: 1793040000000)
        let expected = Data(hexString: "106bfa0c99010804121b74772e6e617664792e636f6d6d756e6974792e737065656463616d1a0563616d2d312080c88ccc97342a390a0d47454e455249435f5449544c451228e6b8ace9809fe785a7e79bb820e99990e9809f2036300ae5898de696b92035303020e585ace5b0ba2a2f0a0f47454e455249435f4d455353414745121ce4b8ade5b1b1e8b7af31e6aeb5353630e8999fe5898de58c97e4b88a")
        XCTAssertEqual(NavdyEvent.encode(.glanceEvent, g).hex, expected.hex)
    }

    // Location / trip messages — expected bytes from Google's protobuf runtime.
    func testPhoneLocationFix() {
        let fix = LocationFixMessage(latitude: 24.821683, longitude: 121.027594, accuracy: 5, altitude: 40.5,
                                     bearing: 90, speed: 13.5, timestamp: 1796900000000)
        XCTAssertEqual(NavdyEvent.encode(.coordinate, fix).hex,
                       "1001aa063609dead2cd159d238401136e49f19c4415e401d0000a0402100000000004044402d0000b44235000058413880a2d8fca5344203677073")
    }

    func testDateTimeConfiguration() {
        let d = DateTimeConfiguration(timestamp: 1796900000000, timezone: "Asia/Taipei", format: .hour24)
        XCTAssertEqual(NavdyEvent.encode(.dateTimeConfiguration, d).hex,
                       "1023ba08160880a2d8fca534120b417369612f5461697065691801")
    }

    func testTripUpdateAck() {
        XCTAssertEqual(NavdyEvent.encode(.tripUpdateAck, TripUpdateAck(tripNumber: 1796900000123, sequenceNumber: 42)).hex,
                       "1053ba0b0908fba2d8fca534102a")
    }

    func testDecodeTripUpdate() throws {
        let bytes = Data(hexString: "1052b20b3208fba2d8fca534102a18e8a9d8fca53420b0092a12096666666666263840119a99999999295e404500008441ad0100008040")
        guard case .tripUpdate(let t) = try NavdyEvent.decode(bytes) else { return XCTFail("not a trip update") }
        XCTAssertEqual(t.tripNumber, 1796900000123)
        XCTAssertEqual(t.sequenceNumber, 42)
        XCTAssertEqual(t.currentPosition?.latitude ?? 0, 24.15, accuracy: 1e-9)
        XCTAssertEqual(t.gpsSpeed, 16.5)
        XCTAssertEqual(t.horizontalAccuracy, 4)
    }

    func testDecodeTransmitLocation() throws {
        guard case .transmitLocation(let t) = try NavdyEvent.decode(Data(hexString: "1034c209020801")) else {
            return XCTFail("not TransmitLocation")
        }
        XCTAssertEqual(t.sendLocation, true)
    }

    func testNegativeInt32IsTenBytes() {
        var w = ProtoWriter()
        w.int32(1, -1)
        XCTAssertEqual(w.data.count, 11)
    }
}

final class DecodeTests: XCTestCase {
    func testDeviceInfoRoundTrip() throws {
        guard case .deviceInfo(let di) = try NavdyEvent.decode(Vectors.deviceInfoEvent) else { return XCTFail() }
        XCTAssertEqual(di.deviceName, "iPhone")
        XCTAssertEqual(di.systemVersion, "27.0")
        XCTAssertEqual(di.platform, DeviceInfo.platformIOS)
        XCTAssertEqual(di.deviceMake, "Apple")
    }

    func testRouteResponse() throws {
        guard case .routeResponse(let r) = try NavdyEvent.decode(Vectors.routeResponseEvent) else { return XCTFail() }
        XCTAssertEqual(r.status, .success)
        XCTAssertEqual(r.label, "台北101")
        XCTAssertEqual(r.requestId, "r1")
        XCTAssertEqual(r.destination, Coordinate(latitude: 25.0, longitude: 121.5))
        XCTAssertEqual(r.results.count, 1)
        XCTAssertEqual(r.results[0].routeId, "R7")
        XCTAssertEqual(r.results[0].lengthMeters, 12345)
        XCTAssertEqual(r.results[0].durationSeconds, 900)
        XCTAssertEqual(r.results[0].via, "國道1號")
    }

    func testManeuver() throws {
        guard case .maneuver(let m) = try NavdyEvent.decode(Vectors.maneuverEvent) else { return XCTFail() }
        XCTAssertEqual(m.currentRoad, "中山路")
        XCTAssertEqual(m.pendingTurn, .left)
        XCTAssertEqual(m.distanceToPendingTurn, "300 m")
        XCTAssertEqual(m.pendingStreet, "民生路")
        XCTAssertEqual(m.eta, "14:05")
        XCTAssertEqual(m.navigationState, .started)
        XCTAssertEqual(m.etaUtcTime, 1_793_040_000_000)
    }

    func testSessionStatus() throws {
        guard case .sessionStatus(let s) = try NavdyEvent.decode(Vectors.sessionStatusEvent) else { return XCTFail() }
        XCTAssertEqual(s.sessionState, .arrived)
        XCTAssertEqual(s.routeId, "R7")
    }

    func testPingDecode() throws {
        guard case .ping = try NavdyEvent.decode(Vectors.pingEvent) else { return XCTFail() }
    }

    func testUnknownTypeIsTolerated() throws {
        var w = ProtoWriter()
        w.int32(2, 999)
        guard case .other(let t) = try NavdyEvent.decode(w.data) else { return XCTFail() }
        XCTAssertEqual(t, 999)
    }
}

final class FramingTests: XCTestCase {
    func testByteByByteReassembly() throws {
        var stream = Framing.frame(Vectors.maneuverEvent)
        stream.append(Vectors.pingFramed)
        stream.append(Framing.frame(Vectors.routeResponseEvent))
        var d = Deframer()
        var got: [Data] = []
        for byte in stream { got += try d.append(Data([byte])) }
        XCTAssertEqual(got, [Vectors.maneuverEvent, Vectors.pingEvent, Vectors.routeResponseEvent])
        XCTAssertEqual(d.bufferedByteCount, 0)
    }

    func testBadHeaderThrows() {
        var d = Deframer()
        XCTAssertThrowsError(try d.append(Data([0x0A, 1, 0, 0, 0, 0])))
    }
}
