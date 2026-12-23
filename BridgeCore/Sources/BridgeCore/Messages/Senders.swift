import Foundation

/// The senders Odit knows, as GET /api/providers lists them. The list is
/// public, so it loads before anyone signs in. A copy ships with the app for
/// the first launch and for working offline.
public struct Senders: Decodable, Sendable {
    public struct Provider: Decodable, Hashable, Sendable {
        public struct Colors: Decodable, Hashable, Sendable {
            public struct Pair: Decodable, Hashable, Sendable {
                public let fg: String
                public let bg: String
            }
            public let light: Pair
            public let dark: Pair
        }
        public struct Logo: Decodable, Hashable, Sendable {
            public let url: URL
            /// A whole tile drawn for dark backgrounds, where the brand has one.
            public let darkTileUrl: URL?
        }

        public let providerKey: String
        public let name: String
        public let colors: Colors?
        public let addresses: [String]
        public let logo: Logo?
    }

    /// Senders that aren't banks but that Odit reads: ride receipts, telecom bills.
    struct Other: Decodable, Sendable {
        struct Matcher: Decodable, Sendable {
            let value: String
            let mode: String
        }
        let label: String
        let addressMatchers: [Matcher]
    }

    public let providers: [Provider]
    let peripherals: [Other]?

    public static let bundled: Senders = {
        guard let url = Bundle.module.url(forResource: "senders", withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let senders = try? JSONDecoder().decode(Senders.self, from: data)
        else { return Senders(providers: [], peripherals: []) }
        return senders
    }()

    /// Matched exactly, capitals included, as the server does.
    public func provider(for address: String) -> Provider? {
        providers.first { $0.addresses.contains(address) }
    }

    /// What to call a sender Odit reads, or nil for one it doesn't know.
    public func name(for address: String) -> String? {
        if let provider = provider(for: address) { return provider.name }
        let lower = address.lowercased()
        return peripherals?.first { other in
            other.addressMatchers.contains {
                let value = $0.value.lowercased()
                return $0.mode == "prefix" ? lower.hasPrefix(value) : lower == value
            }
        }?.label
    }

    /// Personal numbers stay on the Mac. A sender with letters ("CBE") or a
    /// short code ("127") is a business. Seven digits or more is a person's
    /// number, unless Odit knows it: Ethio telecom sends from +251251994,
    /// which 0.2.0 took for a person.
    public func isPersonal(_ address: String) -> Bool {
        if name(for: address) != nil { return false }
        let compact = address.filter { !" -().".contains($0) }
        let digits = compact.hasPrefix("+") ? compact.dropFirst() : Substring(compact)
        guard !digits.isEmpty, digits.allSatisfy({ $0.isASCII && $0.isNumber }) else { return false }
        return digits.count >= 7
    }
}
