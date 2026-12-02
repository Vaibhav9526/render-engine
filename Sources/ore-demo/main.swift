import Foundation
import ORE

let usage = """
usage:
  ore-demo selftest
"""

switch CommandLine.arguments.dropFirst().first {
case "selftest":
    exit(runSelfTests() ? 0 : 1)
default:
    FileHandle.standardError.write(Data((usage + "\n").utf8))
    exit(1)
}
