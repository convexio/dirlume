// Copyright (c) 2026 Convexio GmbH
// SPDX-License-Identifier: MIT

import Classification
import DirlumeCore
import Testing

@testable import DirlumeCLI

@Test func cliArgumentsConsumeOptionsFlagsAndValidateNumbers() throws {
    var parser = Arguments(["--database", "/tmp/index", "--largest", "--limit", "20", "--generation", "3", "root"])
    let database = try parser.required("--database")
    let largest = parser.flag("--largest")
    let repeated = parser.flag("--largest")
    let limit = try parser.number("--limit", in: 1...500)
    let generation = try parser.number("--generation", in: Int64(1)...Int64.max)
    let parent = try parser.option("--parent")
    #expect(database == "/tmp/index" && largest && !repeated)
    #expect(limit == 20 && generation == 3 && parent == nil)
    #expect(parser.remaining == ["root"])

    for (arguments, range) in [(["--limit", "0"], 1...500), (["--limit", "x"], 1...500), (["--limit", "501"], 1...500)] {
        var invalid = Arguments(arguments)
        #expect(throws: UsageError.self) { try invalid.number("--limit", in: range) }
    }
    var missing = Arguments(["--database"])
    #expect(throws: UsageError(errorDescription: "Missing value for --database")) {
        try missing.option("--database")
    }
    var absent = Arguments([String]())
    #expect(throws: DirlumeError.self) { try absent.required("--database") }
}

@Test func cliCacheBindingsRequireKnownGlobalRulesAndAbsolutePaths() throws {
    let rules = try Classifier().rules
    var parser = Arguments(["--bind-cache", "uv.cache=/caches/uv", "x", "--bind-cache", "npm.download=/n"])
    let bindings = try parser.cacheBindings(rules: rules)
    #expect(bindings.map(\.ruleID) == ["uv.cache", "npm.download"])
    #expect(bindings.map(\.root) == [FilePath("/caches/uv"), FilePath("/n")])
    #expect(bindings.first?.family == "uv")
    #expect(parser.remaining == ["x"])
    for value in ["js.dependencies=/p", "uv.cache=relative", "unknown=/x", "uv.cache"] {
        var invalid = Arguments(["--bind-cache", value])
        #expect(throws: DirlumeError.self, "\(value)") { try invalid.cacheBindings(rules: rules) }
    }
}
