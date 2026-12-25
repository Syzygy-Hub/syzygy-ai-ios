import Testing
@testable import SyzygyAI

@Suite("JSONValue text")
struct JSONValueTests {
    @Test func wholeNumbersHaveNoFraction() {
        #expect(JSONValue.number(2.0).stringify() == "2")
        #expect(JSONValue.number(-0.5).stringify() == "-0.5")
        #expect(JSONValue.number(.infinity).stringify() == "null")
    }

    @Test func parseAndStringifyRoundTrip() throws {
        let text = #"{"a":[1,0,true,false,null,1.5],"b":"q\"\\\n\u0001é"}"#
        let value = try JSONValue.parse(text)
        #expect(value.stringify() == text)
        #expect(throws: (any Error).self) { try JSONValue.parse("{oops") }
    }

    @Test func typedAccessors() throws {
        let object = try JSONValue.parse(#"{"s":"x","n":1.5,"i":3,"b":true,"a":[],"o":{}}"#).objectValue
        #expect(object?["s"]?.stringValue == "x")
        #expect(object?["n"]?.numberValue == 1.5)
        #expect(object?["n"]?.intValue == nil)
        #expect(object?["i"]?.intValue == 3)
        #expect(object?["b"]?.boolValue == true)
        #expect(object?["a"]?.arrayValue == [])
        #expect(object?["o"]?.objectValue == [:])
    }
}
