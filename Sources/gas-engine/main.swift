import Dispatch
import Foundation
import UsageEngine

let environment = ProcessInfo.processInfo.environment
let options = EngineOptions.parse(arguments: Array(CommandLine.arguments.dropFirst()), environment: environment)
let engine = EngineBootstrap.make(options: options, environment: environment,
                                  sink: LineSink(writer: StandardOutputWriter(), onBroken: { exit(0) }))
Task.detached {
    await StdioLoop.run(engine: engine, reader: StandardInputReader())
    exit(0)
}
// Setup runs on the main actor, so the main thread must serve the main queue.
dispatchMain()
