import Foundation

public enum SupportTemplateRepoOpened: Equatable {
    case repo(SupportTemplateRepo, isNew: Bool)
    case failed(SupportTemplateRepoOpenError)
}

public enum SupportTemplateRepoOpenError: Error, Equatable {
    case invalidUrl
    case fetch(SupportTemplatesFetchError)
    case notList
}

public struct SupportTemplateRepoFailure: Equatable {
    public let fileName: String
    public let error: SupportTemplatesFileChangeError
}

struct SupportTemplateRepoDownload: Equatable {
    let fileName: String
    let data: Data
}

enum SupportTemplateRepoImport {
    static func open(fetch: SupportTemplatesFetch, url: String, completion: @escaping (Result<SupportTemplateRepo, SupportTemplateRepoOpenError>) -> Void) {
        let trimmed = trimmedString(url)
        guard supportTemplateRepoIsFetchable(trimmed), let fetchUrl = supportTemplatesFetchUrl(trimmed) else {
            completion(.failure(.invalidUrl))
            return
        }
        fetch(fetchUrl, { result in
            switch result {
            case let .failure(error):
                completion(.failure(.fetch(error)))
            case let .success(data):
                if let list = parseSupportTemplateRepoList(data), let repo = SupportTemplateRepo.make(listUrl: trimmed, list: list) {
                    completion(.success(repo))
                } else {
                    completion(.failure(.notList))
                }
            }
        })
    }

    static func download(fetch: SupportTemplatesFetch, entries: [SupportTemplateRepoEntry], completion: @escaping ([SupportTemplateRepoDownload], [SupportTemplateRepoFailure]) -> Void) {
        if entries.isEmpty {
            completion([], [])
            return
        }
        let lock = NSLock()
        var results = [Result<Data, SupportTemplatesFetchError>](repeating: .failure(.noData), count: entries.count)
        var remaining = entries.count
        let finish: (Int, Result<Data, SupportTemplatesFetchError>) -> Void = { index, result in
            lock.lock()
            results[index] = result
            remaining -= 1
            let finished = remaining == 0 ? results : nil
            lock.unlock()
            if let finished {
                self.complete(entries: entries, results: finished, completion: completion)
            }
        }
        for (index, entry) in entries.enumerated() {
            if let url = supportTemplatesFetchUrl(entry.url) {
                fetch(url, { finish(index, $0) })
            } else {
                finish(index, .failure(.noData))
            }
        }
    }

    private static func complete(entries: [SupportTemplateRepoEntry], results: [Result<Data, SupportTemplatesFetchError>], completion: ([SupportTemplateRepoDownload], [SupportTemplateRepoFailure]) -> Void) {
        var downloads: [SupportTemplateRepoDownload] = []
        var failures: [SupportTemplateRepoFailure] = []
        for (entry, result) in zip(entries, results) {
            switch result.mapError(SupportTemplatesFileChangeError.fetch).flatMap({ self.file($0, url: entry.url) }) {
            case let .success(data):
                downloads.append(SupportTemplateRepoDownload(fileName: entry.fileName, data: data))
            case let .failure(error):
                failures.append(SupportTemplateRepoFailure(fileName: entry.fileName, error: error))
            }
        }
        completion(downloads, failures)
    }

    private static func file(_ data: Data, url: String) -> Result<Data, SupportTemplatesFileChangeError> {
        if String(data: data, encoding: .utf8) == nil {
            return .failure(.notText)
        }
        let file = parseSupportTemplatesFile(data)
        if file.questions.isEmpty {
            return .failure(.noTemplates)
        }
        return .success(Data(("{URL}\n" + url + "\n\n" + supportTemplatesFileText(file.sortedQuestions.map(\.question))).utf8))
    }
}
