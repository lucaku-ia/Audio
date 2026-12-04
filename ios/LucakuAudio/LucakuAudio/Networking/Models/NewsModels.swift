import Foundation

// Matches backend/app/api/routes/news.py's NewsItemOut / NewsSourceOut /
// NewsListOut. Not snake-case-converted globally: the shared decoder has no
// key strategy, so every field is mapped explicitly.

struct NewsSourceOut: Decodable {
    let name: String
    let url: String
}

struct NewsItemOut: Decodable {
    let id: String
    let topicKey: String
    /// One of the backend's CATEGORIES; same raw values as `NewsCategory`.
    let category: String
    let title: String
    /// A finished sentence, capped at 110 characters server-side.
    let summary: String
    /// Short text version, one idea per sentence or line.
    let shortVersion: String
    /// Full article text, paragraphs separated by blank lines.
    let body: String
    let sources: [NewsSourceOut]
    let publishedAt: Date
    /// UTC calendar day "YYYY-MM-DD" (kept as text; grouping uses the local day).
    let day: String
    let slot: String
    let read: Bool
    /// Server estimate; optional so older backends still decode.
    let readMinutes: Int?

    enum CodingKeys: String, CodingKey {
        case id, category, title, summary, body, sources, day, slot, read
        case readMinutes = "read_minutes"
        case topicKey = "topic_key"
        case shortVersion = "short_version"
        case publishedAt = "published_at"
    }
}

struct NewsListOut: Decodable {
    let items: [NewsItemOut]
    let nextCursor: String?
    let noFollowMatch: Bool
    /// Language the items are actually written in. Optional so older backends
    /// still decode.
    let language: String?
    /// True when the caller asked for one language and got the other, because
    /// nothing has been written in theirs yet. Without surfacing this,
    /// switching to Spanish silently keeps serving English and reads as the
    /// setting having done nothing at all.
    let languageFallback: Bool?

    enum CodingKeys: String, CodingKey {
        case items, language
        case nextCursor = "next_cursor"
        case noFollowMatch = "no_follow_match"
        case languageFallback = "language_fallback"
    }
}

struct NewsReadAllOut: Decodable {
    let marked: Int
}
