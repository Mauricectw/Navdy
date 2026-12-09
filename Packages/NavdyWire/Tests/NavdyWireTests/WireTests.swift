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
