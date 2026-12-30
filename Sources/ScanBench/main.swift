import Core
import Foundation

// Runs the app's Swift scanner from the command line, for Benchmark/run.py. Not part of the app.
//   ScanBench scan|dupes FOLDER
let arguments = CommandLine.arguments
guard arguments.count == 3 else { print("usage: ScanBench scan|dupes FOLDER"); exit(2) }
var options = ScanOptions()
options.smallestFile = 1; options.smallestFolder = 1
let folder = [URL(fileURLWithPath: arguments[2])]
let events = arguments[1] == "dupes" ? SwiftScanner().copies(in: folder, options) : SwiftScanner().scan(folder, options)
var groups = 0, copies = 0, bytes: Int64 = 0
for try await event in events {
    if case .copies(let files) = event { groups += 1; copies += files.count }
    if case .done(let totals) = event { bytes = totals.disk }
}
print(arguments[1] == "dupes" ? "\(groups) \(copies)" : "\(bytes)")
