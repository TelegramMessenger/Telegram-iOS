import Foundation
import Postbox
import SwiftSignalKit

public func fetchHttpResource(url: String, preserveExactUrl: Bool = false) -> Signal<MediaResourceDataFetchResult, MediaResourceDataFetchError> {
    var urlString: String? = url
    if !preserveExactUrl {
        urlString = url.addingPercentEncoding(withAllowedCharacters: CharacterSet.urlQueryAllowed)
    }
    if let urlString, let url = URL(string: urlString) {
        return Signal { subscriber in
            subscriber.putNext(.reset)
            let task = URLSession.shared.dataTask(with: url) { data, response, error in
                if let data, error == nil, let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) {
                    let fetchResult: MediaResourceDataFetchResult = .dataPart(resourceOffset: 0, data: data, range: 0 ..< Int64(data.count), complete: true)
                    subscriber.putNext(fetchResult)
                    subscriber.putCompletion()
                } else {
                    subscriber.putError(.generic)
                }
            }
            task.resume()
            return ActionDisposable { task.cancel() }
        }
    } else {
        return .never()
    }
}
