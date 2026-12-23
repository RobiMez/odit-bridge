import Foundation

public struct UploadResult: Equatable, Sendable {
    public var sent = 0
    public var new = 0
    /// The server already had these.
    public var already = 0
    /// The server turned these away: no usable date or shape.
    public var unusable = 0
}

public enum UploadError: Error, Equatable {
    /// Signed out on purpose, or this Mac isn't on any account yet.
    case needsSignIn
    case anotherAccount
}

/// Sends the waiting texts, then has the server read them.
@MainActor
struct Uploader {
    let account: Account
    let ledger: Ledger
    var chunk = 50

    private struct Batch: Encodable {
        let clientId: String
        let messages: [OutgoingText]
    }

    private struct Answer: Decodable {
        let received: Int?
        let newMessages: Int?
        let duplicates: Int?
        let unusableDates: Int?
        let unusableMessages: Int?
    }

    /// In order, 50 at a time. The place moves after every 50, so an upload
    /// that stops halfway carries on from there.
    func send(_ waiting: Waiting, sent: (Int) -> Void = { _ in }) async throws -> UploadResult {
        var result = UploadResult()
        for start in stride(from: 0, to: waiting.texts.count, by: chunk) {
            try Task.checkCancellation()
            let texts = Array(waiting.texts[start..<min(start + chunk, waiting.texts.count)])
            let body = try JSONEncoder().encode(Batch(clientId: account.deviceId, messages: texts))
            let answer = try await authorized { server, credential in
                try await server.json(Answer.self, server.request("POST", "api/v2/sync/sms", body: body, as: credential))
            }
            ledger.readingOwed = true
            // No ID: the last text of these 50 is only a stop on the way.
            ledger.place = Place(rowId: texts[texts.count - 1].rowId)
            result.sent += texts.count
            result.new += answer.newMessages ?? 0
            result.already += answer.duplicates ?? 0
            result.unusable += (answer.unusableDates ?? 0) + (answer.unusableMessages ?? 0)
            sent(result.sent)
        }
        ledger.place = waiting.through
        if result.sent > 0 { ledger.lastUpload = Date() }
        return result
    }

    /// Has the server turn uploaded texts into transactions. False when it
    /// didn't finish; it stays owed and the next look asks again.
    func read() async throws -> Bool {
        guard ledger.readingOwed else { return true }
        let body = try JSONSerialization.data(withJSONObject: ["clientId": account.deviceId])
        let finished = try await authorized { server, credential in
            var request = server.request("POST", "api/v2/sync/finalize", body: body, as: credential)
            request.setValue("text/event-stream", forHTTPHeaderField: "Accept")
            let (lines, _) = try await server.retrying {
                let (response, lines) = try await server.transport.lines(request)
                return (lines, response)
            } check: { lines, response in
                // Another reading of this Mac's texts is running. It may have
                // begun before the last ones arrived, so ask again after it.
                if response.statusCode == 409 { throw ServerError.unavailable(status: 409) }
                guard !(200..<300).contains(response.statusCode) else { return }
                var refusal = ""
                for try await line in lines { refusal += line }
                try Server.check(response, Data(refusal.utf8))
            }
            return try await Self.finished(lines)
        }
        if finished { ledger.readingOwed = false }
        return finished
    }

    /// Reads the stream to its end: hanging up early can leave the work
    /// undone. Only `done` means finished.
    static func finished(_ lines: AsyncThrowingStream<String, Error>) async throws -> Bool {
        var event = "", done = false
        do {
            for try await line in lines {
                if line.hasPrefix("event:") {
                    event = line.dropFirst(6).trimmingCharacters(in: .whitespaces)
                } else if line.hasPrefix("data:"), event == "done" {
                    done = true
                }
            }
        } catch is URLError {
            return done
        }
        return done
    }

    /// Runs a call as the account. If its session turns out to have ended, the
    /// device ID takes over: a Mac that is already linked keeps uploading.
    private func authorized<T>(_ call: (Server, Credential) async throws -> T) async throws -> T {
        guard let credential = account.uploading else {
            throw account.link == .anotherAccount ? UploadError.anotherAccount : UploadError.needsSignIn
        }
        do {
            return try await call(account.server, credential)
        } catch ServerError.refused(status: 403, _, _) {
            // The server's word for a device that is someone else's.
            throw UploadError.anotherAccount
        } catch let error as ServerError where error.isAboutSession {
            guard case .session = credential else { throw UploadError.needsSignIn }
            await account.refresh()
            guard case .device? = account.uploading else { throw error }
            do {
                return try await call(account.server, .device(account.deviceId))
            } catch let error as ServerError where error.isAboutSession {
                throw UploadError.needsSignIn
            }
        }
    }
}
