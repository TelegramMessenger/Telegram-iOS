import Foundation
import TelegramCore

let contractLogger: Void = {
    let path = FileManager.default.temporaryDirectory.appendingPathComponent("contract-logs-\(UUID().uuidString)").path
    let logger = TelegramCore.Logger(rootPath: path, basePath: path)
    logger.logToFile = false
    logger.logToConsole = false
    TelegramCore.Logger.setSharedLogger(logger)
}()
