import Tests_Shared_Helpers
@testable import TMDB_Search
@testable import TMDB_Shared_Backend
import XCTest

/// Typing "Internal Affairs" has to surface "Infernal Affairs" (TMDB 10775). TMDB's API search
/// wants every word as typed, so the service searches again with one word left out at a time.
final class TMDBSearchServiceNearMissTests: XCTestCase {
    private var requester: QueryKeyedRequester!
    private var service: TMDBSearchService!

    override func setUp() {
        super.setUp()
        requester = QueryKeyedRequester()
        service = TMDBSearchService(requester: requester)
    }

    /// The payloads are what TMDB returned for these queries, trimmed to the rows that matter.
    func testATypoInOneWordStillFindsTheTitleThroughTheOtherWords() async throws {
        requester.responses = try [
            "Internal Affairs": multi(totalPages: 1, [.tv(19163, "Internal Affairs"), .movie(11060, "Internal Affairs")]),
            "Affairs": multi(totalPages: 14, [
                .movie(11060, "Internal Affairs"),
                .movie(47237, "Intimate Affairs"),
                .movie(10775, "Infernal Affairs"),
            ]),
            "Internal": multi(totalPages: 4, [.movie(11060, "Internal Affairs"), .movie(1, "International Affair")]),
        ]

        let page = try await service.search(scope: .multi, query: "Internal Affairs", page: nil).get()

        XCTAssertEqual(page.items.map(\.id), ["tvShow-19163", "movie-11060", "movie-10775"], "exact hits, then the near miss, each once")
        XCTAssertEqual(requester.queries, ["Internal Affairs", "Affairs", "Internal"])
        XCTAssertFalse(page.hasMore, "near misses must not switch on endless scrolling")
    }

    func testAQueryWithMorePagesSkipsTheNearMissSearch() async throws {
        requester.responses = try ["Internal Affairs": multi(totalPages: 2, [.movie(11060, "Internal Affairs")])]

        _ = await service.search(scope: .multi, query: "Internal Affairs", page: nil)

        XCTAssertEqual(requester.queries, ["Internal Affairs"])
    }

    func testLaterPagesSkipTheNearMissSearch() async throws {
        requester.responses = try ["Internal Affairs": multi(totalPages: 2, [.movie(11060, "Internal Affairs")])]

        _ = await service.search(scope: .multi, query: "Internal Affairs", page: 2)

        XCTAssertEqual(requester.queries, ["Internal Affairs"])
    }

    /// One word leaves nothing to search by, and every extra word costs another request.
    func testOnlyQueriesOfTwoToFourWordsGetANearMissSearch() async throws {
        let long = "the lord of the rings"
        requester.responses = try ["Internl": multi(totalPages: 1, []), long: multi(totalPages: 1, [])]

        _ = await service.search(scope: .multi, query: "Internl", page: nil)
        _ = await service.search(scope: .multi, query: long, page: nil)

        XCTAssertEqual(requester.queries, ["Internl", long])
    }

    /// A retry that fails just adds nothing: the search itself already succeeded.
    func testAFailedRetryKeepsTheResultsAlreadyFound() async throws {
        requester.responses = try [
            "Internal Affairs": multi(totalPages: 1, [.movie(11060, "Internal Affairs")]),
            "Internal": multi(totalPages: 1, [.movie(10775, "Infernal Affairs")]),
        ]

        let page = try await service.search(scope: .multi, query: "Internal Affairs", page: nil).get()

        XCTAssertEqual(page.items.map(\.tmdbID), [11060, 10775])
    }

    /// The same retry works for every scope; the movie scope maps through its own model.
    func testTheMovieScopeFindsNearMissesToo() async throws {
        requester.responses = try [
            "Internal Affairs": JSONFixture.decode(MovieListResultModel.self, from: """
            {"page": 1, "total_pages": 1, "total_results": 1,
             "results": [{"id": 11060, "title": "Internal Affairs", "overview": "", "vote_average": 6.4}]}
            """),
            "Affairs": JSONFixture.decode(MovieListResultModel.self, from: """
            {"page": 1, "total_pages": 11, "total_results": 206,
             "results": [{"id": 10775, "title": "Infernal Affairs", "overview": "", "vote_average": 7.9}]}
            """),
        ]

        let page = try await service.search(scope: .movies, query: "Internal Affairs", page: nil).get()

        XCTAssertEqual(page.items.map(\.tmdbID), [11060, 10775])
        XCTAssertEqual(requester.requestedPaths, ["search/movie", "search/movie", "search/movie"])
    }

    // MARK: - Fixtures

    private func multi(totalPages: Int, _ rows: [Row]) throws -> TrendingAllResultModel {
        try JSONFixture.decode(TrendingAllResultModel.self, from: """
        {"page": 1, "total_pages": \(totalPages), "total_results": \(rows.count),
         "results": [\(rows.map(\.json).joined(separator: ","))]}
        """)
    }
}

/// One `search/multi` result, as TMDB spells it: movies carry a `title`, shows a `name`.
private struct Row {
    let json: String

    static func movie(_ id: Int, _ title: String) -> Row {
        Row(json: #"{"adult": false, "id": \#(id), "title": "\#(title)", "media_type": "movie", "popularity": 1.0}"#)
    }

    static func tv(_ id: Int, _ name: String) -> Row {
        Row(json: #"{"adult": false, "id": \#(id), "name": "\#(name)", "media_type": "tv", "popularity": 1.0}"#)
    }
}

/// Answers by the `query` parameter, which the shared `StubTMDBAPIRequester` (keyed by path)
/// cannot tell apart. Requests here run one after another, so it needs no lock.
private final class QueryKeyedRequester: TMDBAPIRequesting, @unchecked Sendable {
    var responses: [String: Any] = [:]
    private(set) var queries: [String] = []
    private(set) var requestedPaths: [String] = []

    func request<T: Decodable>(_ endpoint: TMDBEndpoint) async throws -> T {
        let query = endpoint.extraQuery()?["query"] ?? ""
        queries.append(query)
        requestedPaths.append(endpoint.path())
        guard let response = responses[query] as? T else { throw URLError(.resourceUnavailable) }
        return response
    }

    func request<T: Decodable>(_ endpoint: TMDBEndpoint) async -> Result<T, TMDBAPIError> {
        do {
            let value: T = try await request(endpoint)
            return .success(value)
        } catch {
            return .failure(.networkError(error: error))
        }
    }
}
