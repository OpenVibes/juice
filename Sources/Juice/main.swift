import Foundation
import SwiftUI
import AppKit

let args = Array(CommandLine.arguments.dropFirst())
if args.first == "--probe" {
    let sem = DispatchSemaphore(value: 0)
    Task.detached {
        await Probe.run(args: Array(args.dropFirst()))
        sem.signal()
    }
    sem.wait()
    exit(0)
}

if ProcessInfo.processInfo.environment["JUICE_SNAPSHOT"] != nil || ProcessInfo.processInfo.environment["JUICE_RECORD"] != nil {
    MainActor.assumeIsolated {
        _ = Recorder.runIfRequested() || SnapshotRunner.runIfRequested()
    }
    exit(0)
}

JuiceApp.main()
