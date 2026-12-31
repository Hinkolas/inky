import AppKit
import Testing
@testable import InkyCore

@Suite struct FinderTests {
    @Test func deletesEveryFileAtOnce() throws {
        let paths = ["/Applications/Pako.app", "/Library/Caches/A \"quoted\" \\ näme"]
        let event = Finder.deleteEvent(paths)
        #expect(event.eventClass == AEEventClass(kAECoreSuite))
        #expect(event.eventID == AEEventID(kAEDelete))
        let files = try #require(event.paramDescriptor(forKeyword: keyDirectObject))
        #expect(files.numberOfItems == 2)
        #expect((1...2).map { files.atIndex($0)?.fileURLValue?.path } == paths)
    }

    @Test func emptiesTheTrashAsFindersDictionarySays() {
        func spelled(_ code: UInt32) -> String {
            String(decoding: [24, 16, 8, 0].map { UInt8(truncatingIfNeeded: code >> $0) }, as: UTF8.self)
        }
        let event = Finder.emptyTrashEvent()
        #expect(spelled(event.eventClass) + spelled(event.eventID) == "fndrempt")
    }

    @Test func saysWhatFinderCouldNotDo() throws {
        func reply(_ code: Int32, _ message: String? = nil) -> NSAppleEventDescriptor {
            let reply = Finder.emptyTrashEvent()
            reply.setParam(NSAppleEventDescriptor(int32: code), forKeyword: AEKeyword(keyErrorNumber))
            if let message { reply.setParam(NSAppleEventDescriptor(string: message), forKeyword: AEKeyword(keyErrorString)) }
            return reply
        }

        try Finder.check(Finder.emptyTrashEvent())
        try Finder.check(reply(0))
        // Canceled by the user.
        try Finder.check(reply(-128))
        #expect(throws: InkyError.self) { try Finder.check(reply(-10000)) }
        #expect(Finder.failure(-10000, "The item is in use.")?.message == "The item is in use.")
        // Not allowed to control Finder.
        #expect(Finder.failure(-1743, nil)?.message.contains("Automation") == true)
    }
}
