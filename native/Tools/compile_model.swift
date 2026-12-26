// Übersetzt LaMa.mlpackage in das Laufzeitformat .mlmodelc (ersetzt coremlcompiler aus Xcode).
import CoreML
import Foundation
let args = CommandLine.arguments
let compiled = try MLModel.compileModel(at: URL(fileURLWithPath: args[1]))
let target = URL(fileURLWithPath: args[2])
try? FileManager.default.removeItem(at: target)
try FileManager.default.moveItem(at: compiled, to: target)
