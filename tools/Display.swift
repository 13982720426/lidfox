import Foundation
import CoreGraphics

// 在登录用户的图形会话中读取显示状态，不采集屏幕内容。
let file = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Logs/LidFox-display.log")
let fmt = DateFormatter()
fmt.dateFormat = "yyyy-MM-dd HH:mm:ss"
var last = ""
var ticks = 0
while true {
    autoreleasepool {
        let id = CGMainDisplayID()
        let state = "main=\(id) online=\(CGDisplayIsOnline(id)) active=\(CGDisplayIsActive(id)) asleep=\(CGDisplayIsAsleep(id)) size=\(CGDisplayPixelsWide(id))x\(CGDisplayPixelsHigh(id))"
        ticks += 1
        if state != last || ticks >= 60 {
            let line = "\(fmt.string(from: Date())) \(state)\n"
            if CommandLine.arguments.contains("--once") { print(state); exit(0) }
            if let size = try? file.resourceValues(forKeys: [.fileSizeKey]).fileSize, size > 1048576 {
                let old = file.appendingPathExtension("old")
                try? FileManager.default.removeItem(at: old)
                try? FileManager.default.moveItem(at: file, to: old)
            }
            if !FileManager.default.fileExists(atPath: file.path) { FileManager.default.createFile(atPath: file.path, contents: nil) }
            if let handle = try? FileHandle(forWritingTo: file) {
                handle.seekToEndOfFile()
                handle.write(Data(line.utf8))
                handle.closeFile()
                last = state
                ticks = 0
            }
        }
    }
    Thread.sleep(forTimeInterval: 2)
}
