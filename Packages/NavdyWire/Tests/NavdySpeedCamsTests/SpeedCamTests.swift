import XCTest
@testable import NavdySpeedCams

final class DirectionTests: XCTestCase {
    func testHeadings() {
        XCTAssertEqual(SpeedCamera.heading(fromDirection: "北向南"), 180)
        XCTAssertEqual(SpeedCamera.heading(fromDirection: "南向北"), 0)
        XCTAssertEqual(SpeedCamera.heading(fromDirection: "西向東"), 90)
        XCTAssertEqual(SpeedCamera.heading(fromDirection: "東往西"), 270)
        XCTAssertEqual(SpeedCamera.heading(fromDirection: "北上"), 0)
        XCTAssertEqual(SpeedCamera.heading(fromDirection: "南下(超速)"), 180)
        XCTAssertEqual(SpeedCamera.heading(fromDirection: "往南"), 180)
        XCTAssertEqual(SpeedCamera.heading(fromDirection: "南向"), 180)
        XCTAssertNil(SpeedCamera.heading(fromDirection: "東西雙向"))
        XCTAssertNil(SpeedCamera.heading(fromDirection: "南北雙向(超速闖紅燈)"))
        XCTAssertNil(SpeedCamera.heading(fromDirection: "順向(往機場方向)"))
        XCTAssertNil(SpeedCamera.heading(fromDirection: ""))
    }

    /// Spellings seen in the real 警政署 dataset (NPA_TD1.csv, Dec 2026).
    func testRealDatasetSpellings() {
        XCTAssertEqual(SpeedCamera.heading(fromDirection: "西南向東北"), 45)
        XCTAssertEqual(SpeedCamera.heading(fromDirection: "西北向東南"), 135)
        XCTAssertEqual(SpeedCamera.heading(fromDirection: "東北向西南"), 225)
        XCTAssertEqual(SpeedCamera.heading(fromDirection: "東南向西北"), 315)
        XCTAssertEqual(SpeedCamera.heading(fromDirection: "北向"), 0)
        XCTAssertEqual(SpeedCamera.heading(fromDirection: "西向(區間測速)"), 270)
        XCTAssertEqual(SpeedCamera.heading(fromDirection: "南下車道"), 180)
        XCTAssertEqual(SpeedCamera.heading(fromDirection: "往北上方向"), 0)
        XCTAssertEqual(SpeedCamera.heading(fromDirection: "介壽路往北"), 0)
        XCTAssertEqual(SpeedCamera.heading(fromDirection: "東往西向"), 270)
        XCTAssertNil(SpeedCamera.heading(fromDirection: "東西向"))
        XCTAssertNil(SpeedCamera.heading(fromDirection: "南北向"))
        XCTAssertNil(SpeedCamera.heading(fromDirection: "往南崁方向"))      // 南崁 is a place
        XCTAssertNil(SpeedCamera.heading(fromDirection: "南向60北向70"))    // both ways
        XCTAssertNil(SpeedCamera.heading(fromDirection: "南向北(區間測速) 北向南(區間測速)"))
        XCTAssertNil(SpeedCamera.heading(fromDirection: "往大溪方向"))
        XCTAssertNil(SpeedCamera.heading(fromDirection: "單向"))
    }
}

final class ParserTests: XCTestCase {
    func testNPACsv() throws {
        let csv = """
        \u{FEFF}CityName,RegionName,Address,DeptNm,BranchNm,Longitude,Latitude,direct,limit
        設置縣市,設置市區鄉鎮,設置地址,管轄警局,管轄分局,經度,緯度,拍攝方向,速限
        宜蘭縣,宜蘭市,宜興橋南端(往羅東)+50m南下,宜蘭縣政府警察局,宜蘭分局,121.75987,24.760712,北向南,50
        金門縣,金城鎮,"環島南路小西門路段, 近路口",金門縣警察局,金城分局,118.32414,24.413134,東西雙向,60
        某縣,某區,沒有座標,某局,某分局,,,雙向,50
        宜蘭縣,宜蘭市,宜興橋南端(往羅東)+50m南下,宜蘭縣政府警察局,宜蘭分局,121.75987,24.760712,北向南,50
        """
        let cams = try SpeedCameraParser.parse(Data(csv.utf8))
        XCTAssertEqual(cams.count, 2)   // row without coordinates skipped, duplicate removed
        XCTAssertEqual(cams[0].speedLimit, 50)
        XCTAssertEqual(cams[0].enforcedHeading, 180)
        XCTAssertEqual(cams[1].address, "環島南路小西門路段, 近路口")
        XCTAssertNil(cams[1].enforcedHeading)
    }

    func testChineseHeadersAndSwappedColumns() throws {
        let csv = "設置縣市,行政區,設置地點,座標緯度,座標經度,拍攝方向,速限\r\n臺中市,西屯區,台灣大道三段,120.6469,24.1631,東向西,60公里\r\n"
        let cams = try SpeedCameraParser.parse(Data(csv.utf8))
        XCTAssertEqual(cams.count, 1)
        XCTAssertEqual(cams[0].latitude, 24.1631, accuracy: 1e-9)
        XCTAssertEqual(cams[0].longitude, 120.6469, accuracy: 1e-9)
        XCTAssertEqual(cams[0].speedLimit, 60)
        XCTAssertEqual(cams[0].enforcedHeading, 270)
    }

    func testJSON() throws {
        let json = """
        {"result":{"records":[
          {"CityName":"連江縣","RegionName":"北竿鄉","Address":"塘岐村168號前","Longitude":"119.99763","Latitude":"26.223022","direct":"順向(往機場方向)","limit":"30"},
          {"CityName":"宜蘭縣","Address":"中山路1段560號前北上","Longitude":121.76105,"Latitude":24.738028,"direct":"南向北","limit":60}
        ]}}
        """
        let cams = try SpeedCameraParser.parse(Data(json.utf8))
        XCTAssertEqual(cams.count, 2)
        XCTAssertEqual(cams[1].speedLimit, 60)
        XCTAssertEqual(cams[1].enforcedHeading, 0)
    }

    func testRejectsNoCoordinates() {
        XCTAssertThrowsError(try SpeedCameraParser.parse(Data("名稱,地點\nA,B\n".utf8)))
    }
}

final class AlerterTests: XCTestCase {
    // Camera on a north-south road in Taichung, enforcing southbound traffic, limit 50.
    let cam = SpeedCamera(latitude: 24.15, longitude: 120.65, address: "測試路", direction: "北向南", speedLimit: 50)

    func fix(metersNorthOfCamera m: Double, course: Double, kmh: Double) -> LocationFix {
        let (lat, lon) = Geo.offset(cam.latitude, cam.longitude, meters: m, bearing: 0)
        return LocationFix(latitude: lat, longitude: lon, speed: kmh / 3.6, course: course)
    }

    func testWarnsOnceWhenApproachingInEnforcedDirection() {
        let a = SpeedCamAlerter(cameras: [cam])
        XCTAssertNil(a.update(fix(metersNorthOfCamera: 900, course: 180, kmh: 60)))   // 60 km/h → 600 m
        let alert = a.update(fix(metersNorthOfCamera: 580, course: 180, kmh: 60))
        XCTAssertEqual(alert?.kind, .approaching)
        XCTAssertEqual(alert?.distance ?? 0, 580, accuracy: 1)
        XCTAssertNil(a.update(fix(metersNorthOfCamera: 400, course: 180, kmh: 45)))   // already warned
    }

    func testOverspeedNearCamera() {
        let a = SpeedCamAlerter(cameras: [cam])
        XCTAssertEqual(a.update(fix(metersNorthOfCamera: 550, course: 180, kmh: 70))?.kind, .approaching)
        XCTAssertNil(a.update(fix(metersNorthOfCamera: 300, course: 180, kmh: 70)))
        XCTAssertEqual(a.update(fix(metersNorthOfCamera: 150, course: 180, kmh: 70))?.kind, .overspeed)
        XCTAssertNil(a.update(fix(metersNorthOfCamera: 100, course: 180, kmh: 70)))
    }

    func testIgnoresOppositeDirectionAndCameraBehind() {
        let a = SpeedCamAlerter(cameras: [cam])
        // Northbound, south of the camera: ahead of us, but enforces the other carriageway.
        let (lat, lon) = Geo.offset(cam.latitude, cam.longitude, meters: 400, bearing: 180)
        XCTAssertNil(a.update(LocationFix(latitude: lat, longitude: lon, speed: 60 / 3.6, course: 0)))
        // Southbound but already past it (camera is behind / north of us).
        XCTAssertNil(a.update(LocationFix(latitude: lat, longitude: lon, speed: 60 / 3.6, course: 180)))
    }

    func testQuietWhenSlowOrNoCourse() {
        let a = SpeedCamAlerter(cameras: [cam])
        XCTAssertNil(a.update(fix(metersNorthOfCamera: 300, course: 180, kmh: 5)))
        XCTAssertNil(a.update(fix(metersNorthOfCamera: 300, course: -1, kmh: 50)))
    }

    func testRearmsAfterLeaving() {
        let a = SpeedCamAlerter(cameras: [cam])
        XCTAssertNotNil(a.update(fix(metersNorthOfCamera: 500, course: 180, kmh: 60)))
        _ = a.update(fix(metersNorthOfCamera: 3000, course: 0, kmh: 60))   // drove away
        XCTAssertNotNil(a.update(fix(metersNorthOfCamera: 500, course: 180, kmh: 60)))
    }

    func testIgnoresCameraOnSlowerParallelRoad() {
        let a = SpeedCamAlerter(cameras: [cam])   // limit 50
        XCTAssertNil(a.update(fix(metersNorthOfCamera: 800, course: 180, kmh: 102)))
        XCTAssertNil(a.update(fix(metersNorthOfCamera: 150, course: 180, kmh: 102)))
    }

    func testNoOverspeedAtTheLimit() {
        let a = SpeedCamAlerter(cameras: [cam])   // limit 50
        XCTAssertEqual(a.update(fix(metersNorthOfCamera: 500, course: 180, kmh: 52))?.kind, .approaching)
        XCTAssertNil(a.update(fix(metersNorthOfCamera: 150, course: 180, kmh: 52)))
    }

    func testText() {
        let alert = SpeedCamAlert(kind: .approaching, camera: cam, distance: 480, speedKmh: 60)
        XCTAssertEqual(SpeedCamText.title(alert), "測速照相 限速 50")
        XCTAssertEqual(SpeedCamText.subtitle(alert), "前方 500 公尺")
        XCTAssertEqual(SpeedCamText.spoken(alert), "前方500 公尺有測速照相，限速50")
    }
}
