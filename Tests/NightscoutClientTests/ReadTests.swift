import XCTest
import AsyncHTTPClient
import NIO
import NIOHTTP1
@testable import NightscoutClient

final class ReadTests: XCTestCase {
    private let group = MultiThreadedEventLoopGroup(numberOfThreads: 1)
    private var server: Channel?
    private var service: NightscoutService!

    override func tearDownWithError() throws {
        try service?.syncShutdown()
        try server?.close().wait()
        try group.syncShutdownGracefully()
    }

    private func serve(_ status: HTTPResponseStatus?, body: String?) throws {
        let server = try ServerBootstrap(group: group)
            .childChannelInitializer { channel in
                channel.pipeline.configureHTTPServerPipeline().flatMap {
                    channel.pipeline.addHandler(Responder(status: status, body: body))
                }
            }
            .bind(host: "127.0.0.1", port: 0).wait()
        self.server = server
        let port = try XCTUnwrap(server.localAddress?.port)
        service = NightscoutService(baseURL: URL(string: "http://127.0.0.1:\(port)")!, secret: "test", nowDateProvider: Date.init)
    }

    func testReadsShareTheOriginalDeadline() async throws {
        try serve(.ok, body: "[]")
        let options = NightscoutService.ReadOptions(timeout: .milliseconds(250), strict: true)
        _ = try await service.getTreatments(startDate: Date(), endDate: nil, options: options)
        try await Task.sleep(nanoseconds: 300_000_000)
        do {
            _ = try await service.getCarbTreatments(startDate: Date(), endDate: nil, options: options)
            XCTFail("A later read should not restart the timeout")
        } catch let error as HTTPClientError {
            XCTAssertEqual(error, .deadlineExceeded)
        }
    }

    func testTimeoutBeforeHeaders() async throws {
        try serve(nil, body: nil)
        try await expectTimeout()
    }

    func testTimeoutAfterHeaders() async throws {
        try serve(.ok, body: nil)
        try await expectTimeout()
    }

    private func expectTimeout() async throws {
        do {
            _ = try await service.getEGVs(startDate: Date(), endDate: nil, options: .init(timeout: .milliseconds(100)))
            XCTFail("Expected a timeout")
        } catch let error as HTTPClientError {
            XCTAssertEqual(error, .deadlineExceeded)
        }
    }

    func testStrictReadAcceptsEmptyArray() async throws {
        try serve(.ok, body: "[]")
        let values = try await service.getEGVs(startDate: Date(), endDate: nil, options: .init(strict: true))
        XCTAssertTrue(values.isEmpty)
    }

    func testStrictReadRejectsNonSuccessEvenWithValidBody() async throws {
        try serve(.serviceUnavailable, body: "[]")
        do {
            _ = try await service.getTreatments(startDate: Date(), endDate: nil, options: .init(strict: true))
            XCTFail("Expected HTTP 503")
        } catch NightscoutServiceError.httpStatus(503) {}
    }

    func testOnlyStrictReadsRejectInvalidDeviceData() async throws {
        try serve(.ok, body: "{}")
        let values = try await service.getDeviceStatuses(startDate: Date(), endDate: nil)
        XCTAssertTrue(values.isEmpty)
        do {
            _ = try await service.getDeviceStatuses(startDate: Date(), endDate: nil, options: .init(strict: true))
            XCTFail("Expected a decoding error")
        } catch is DecodingError {}
    }
}

private final class Responder: ChannelInboundHandler {
    typealias InboundIn = HTTPServerRequestPart
    typealias OutboundOut = HTTPServerResponsePart

    let status: HTTPResponseStatus?
    let body: String?

    init(status: HTTPResponseStatus?, body: String?) {
        self.status = status
        self.body = body
    }

    func channelRead(context: ChannelHandlerContext, data: NIOAny) {
        guard case .end = unwrapInboundIn(data) else { return }
        guard let status = status else { return }
        var head = HTTPResponseHead(version: .http1_1, status: status)
        head.headers.add(name: "Content-Length", value: String(body?.utf8.count ?? 2))
        context.writeAndFlush(wrapOutboundOut(.head(head)), promise: nil)
        guard let body else { return }
        context.write(wrapOutboundOut(.body(.byteBuffer(ByteBuffer(string: body)))), promise: nil)
        context.writeAndFlush(wrapOutboundOut(.end(nil)), promise: nil)
    }
}
