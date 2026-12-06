import Foundation
import TMDB_Shared_Backend

/// One call for all seven TMDB search endpoints, returning rows the UI can render without
/// knowing which endpoint produced them.
public protocol TMDBSearchServicing {
    func search(
        scope: SearchScope,
        query: String,
        filters: SearchFilters,
        page: Int?
    ) async -> Result<SearchResultPage, Error>

    /// Today's trending movies, shows and people — what the page offers before anything is typed.
    func trending() async -> Result<[SearchResultItem], Error>
}

public extension TMDBSearchServicing {
    /// Unfiltered search, for call sites that have no filter UI.
    func search(scope: SearchScope, query: String, page: Int?) async -> Result<SearchResultPage, Error> {
        await search(scope: scope, query: query, filters: SearchFilters(), page: page)
    }
}

public struct TMDBSearchService: TMDBSearchServicing {
    private let requester: TMDBAPIRequesting

    public init(requester: TMDBAPIRequesting) {
        self.requester = requester
    }

    public func search(
        scope: SearchScope,
        query: String,
        filters: SearchFilters,
        page: Int?
    ) async -> Result<SearchResultPage, Error> {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return .success(SearchResultPage(items: [], page: 1, totalPages: 1))
        }

        // A filter left over from another scope must not leak into a request that scope cannot
        // honour — the picker hides those chips, but the values survive a scope switch.
        let filters = filters.narrowed(to: scope)

        do {
            let results = try await search(scope, trimmed, filters, page)
            // Only a first page that is also the last one: a query with more pages to scroll
            // through already found plenty.
            guard (page ?? 1) == 1, !results.hasMore else { return .success(results) }
            return .success(await addingNearMisses(to: results, scope, trimmed, filters))
        } catch {
            return .failure(error)
        }
    }

    /// The longest query that gets a near-miss search, since that costs one request per word.
    static let maxNearMissWords = 4

    private func search(
        _ scope: SearchScope,
        _ query: String,
        _ filters: SearchFilters,
        _ page: Int?
    ) async throws -> SearchResultPage {
        switch scope {
        case .multi: return try await multi(query, filters, page)
        case .movies: return try await movies(query, filters, page)
        case .tvShows: return try await tvShows(query, filters, page)
        case .people: return try await people(query, filters, page)
        case .collections: return try await collections(query, filters, page)
        case .companies: return try await companies(query, page)
        case .keywords: return try await keywords(query, page)
        }
    }

    /// TMDB's API only returns titles containing every word as typed, so one typo hides the
    /// title: "Internal Affairs" never finds "Infernal Affairs", though tmdb.org's own search
    /// box does. Searching again with each word left out in turn finds it through the words that
    /// were typed right; `NearMiss` then keeps only the titles the whole query nearly spells.
    private func addingNearMisses(
        to results: SearchResultPage,
        _ scope: SearchScope,
        _ query: String,
        _ filters: SearchFilters
    ) async -> SearchResultPage {
        let words = query.split(whereSeparator: \.isWhitespace)
        guard (2 ... Self.maxNearMissWords).contains(words.count) else { return results }

        var seen = Set(results.items.map(\.id))
        var nearMisses: [SearchResultItem] = []
        for index in words.indices {
            var rest = words
            rest.remove(at: index)
            // A failed retry just means no extra rows; the search itself already succeeded.
            guard let page = try? await search(scope, rest.joined(separator: " "), filters, nil) else { continue }
            nearMisses += page.items.filter { NearMiss.matches($0.title, query: query) && seen.insert($0.id).inserted }
        }
        return SearchResultPage(items: results.items + nearMisses, page: results.page, totalPages: results.totalPages)
    }

    public func trending() async -> Result<[SearchResultItem], Error> {
        do {
            let response: TrendingAllResultModel = try await requester.request(.trendingAll())
            // Same payload shape as `search/multi`, so it maps through the same rows.
            return .success(response.results.compactMap(SearchResultItem.init(multiItem:)))
        } catch {
            return .failure(error)
        }
    }

    // MARK: - One endpoint each

    private func multi(_ query: String, _ filters: SearchFilters, _ page: Int?) async throws -> SearchResultPage {
        let response: TrendingAllResultModel = try await requester.request(.searchMulti(
            query: query,
            includeAdult: filters.includeAdult,
            language: filters.language,
            page: page
        ))
        return SearchResultPage(
            items: response.results.compactMap(SearchResultItem.init(multiItem:)),
            page: response.page,
            totalPages: response.totalPages
        )
    }

    private func movies(_ query: String, _ filters: SearchFilters, _ page: Int?) async throws -> SearchResultPage {
        let response: MovieListResultModel = try await requester.request(.searchMovie(
            query: query,
            includeAdult: filters.includeAdult,
            language: filters.language,
            primaryReleaseYear: filters.primaryReleaseYear,
            page: page,
            region: filters.region,
            year: filters.year
        ))
        return SearchResultPage(
            items: response.results.map(SearchResultItem.init(movie:)),
            page: response.page,
            totalPages: response.totalPages
        )
    }

    private func tvShows(_ query: String, _ filters: SearchFilters, _ page: Int?) async throws -> SearchResultPage {
        let response: TVShowListResultModel = try await requester.request(.searchTVShows(
            query: query,
            includeAdult: filters.includeAdult,
            language: filters.language,
            firstAirDateYear: filters.firstAirDateYear,
            page: page,
            year: filters.year
        ))
        return SearchResultPage(
            items: response.results.map(SearchResultItem.init(tvShow:)),
            page: response.page,
            totalPages: response.total_pages
        )
    }

    private func people(_ query: String, _ filters: SearchFilters, _ page: Int?) async throws -> SearchResultPage {
        let response: PersonListResultModel = try await requester.request(.searchPerson(
            query: query,
            includeAdult: filters.includeAdult,
            language: filters.language,
            page: page
        ))
        return SearchResultPage(
            items: response.results.map(SearchResultItem.init(person:)),
            page: response.page,
            totalPages: response.totalPages
        )
    }

    private func collections(
        _ query: String,
        _ filters: SearchFilters,
        _ page: Int?
    ) async throws -> SearchResultPage {
        let response: CollectionSearchResultModel = try await requester.request(
            .searchCollection(
                query: query,
                includeAdult: filters.includeAdult,
                language: filters.language,
                page: page,
                region: filters.region
            )
        )
        return SearchResultPage(
            items: response.results.map(SearchResultItem.init(collection:)),
            page: response.page,
            totalPages: response.totalPages
        )
    }

    private func companies(_ query: String, _ page: Int?) async throws -> SearchResultPage {
        let response: CompanySearchResultModel = try await requester.request(.searchCompany(query: query, page: page))
        return SearchResultPage(
            items: response.results.map(SearchResultItem.init(company:)),
            page: response.page,
            totalPages: response.totalPages
        )
    }

    private func keywords(_ query: String, _ page: Int?) async throws -> SearchResultPage {
        let response: KeywordSearchResultModel = try await requester.request(.searchKeyword(query: query, page: page))
        return SearchResultPage(
            items: response.results.map(SearchResultItem.init(keyword:)),
            page: response.page,
            totalPages: response.totalPages
        )
    }
}

// MARK: - Row mapping

extension SearchResultItem {
    init(movie: TMDBMovieModel) {
        self.init(
            tmdbID: movie.id,
            kind: .movie,
            title: movie.title,
            subtitle: movie.release_date,
            overview: movie.overview,
            imagePath: movie.poster_path,
            voteAverage: Double(movie.vote_average)
        )
    }

    init(tvShow: TVShow) {
        self.init(
            tmdbID: tvShow.id,
            kind: .tvShow,
            title: tvShow.name,
            subtitle: tvShow.first_air_date,
            overview: tvShow.overview,
            imagePath: tvShow.poster_path,
            voteAverage: tvShow.vote_average
        )
    }

    init(person: PersonModel) {
        self.init(
            tmdbID: person.id,
            kind: .person,
            title: person.name,
            subtitle: person.knownForDepartment,
            overview: person.knownFor.compactMap { $0.title ?? $0.name }.joined(separator: ", "),
            imagePath: person.profilePath
        )
    }

    init(collection: MovieCollectionSummary) {
        self.init(
            tmdbID: collection.id,
            kind: .collection,
            title: collection.name,
            overview: collection.overview,
            imagePath: collection.posterPath
        )
    }

    init(company: CompanySummary) {
        self.init(
            tmdbID: company.id,
            kind: .company,
            title: company.name,
            subtitle: company.originCountry,
            imagePath: company.logoPath
        )
    }

    init(keyword: Keyword) {
        self.init(tmdbID: keyword.id, kind: .keyword, title: keyword.name)
    }

    /// `search/multi` mixes media types in one array; anything unrecognised is dropped rather
    /// than rendered as a blank row.
    init?(multiItem: TrendingAllItem) {
        switch multiItem.mediaType {
        case "movie":
            self.init(
                tmdbID: multiItem.id,
                kind: .movie,
                title: multiItem.title ?? multiItem.originalTitle ?? "",
                subtitle: multiItem.releaseDate,
                overview: multiItem.overview,
                imagePath: multiItem.posterPath,
                voteAverage: multiItem.voteAverage
            )
        case "tv":
            self.init(
                tmdbID: multiItem.id,
                kind: .tvShow,
                title: multiItem.name ?? multiItem.originalName ?? "",
                subtitle: multiItem.firstAirDate,
                overview: multiItem.overview,
                imagePath: multiItem.posterPath,
                voteAverage: multiItem.voteAverage
            )
        case "person":
            self.init(
                tmdbID: multiItem.id,
                kind: .person,
                title: multiItem.name ?? multiItem.originalName ?? "",
                subtitle: multiItem.knownForDepartment,
                imagePath: multiItem.profilePath
            )
        default:
            return nil
        }
    }
}
