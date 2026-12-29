import XCTest
@testable import NightscoutClient

final class NightscoutClientTests: XCTestCase {
    
    let service = NightscoutService(baseURL: URL(string: "https://gestrich-sugar-test.herokuapp.com")!, secret: "RS89JLJ9A6YR", nowDateProvider: {Date()})
    
    func shutdown() throws {
        try service.syncShutdown()
    }
    
    func testExample() async throws {
        defer { try? service.syncShutdown() }
        guard let otp = ProcessInfo.processInfo.environment["NIGHTSCOUT_TEST_CARB_OTP"] else {
            throw XCTSkip("This integration test writes to Nightscout and needs an explicit test OTP.")
        }

//        let profile = try await service.getProfiles()
//        print(profile)
//        try await service.deliverBolus(amountInUnits: 1.0, otp: 12345)
        let _ = try await service.deliverCarbs(amountInGrams: 2, amountInHours: 3, otp: otp)
    }
}
