import XCTest
import TabbyCore
import TabbyTerminal

final class TabbySwiftTests: XCTestCase {
    func testColorSchemeRegistryLoadsAllSchemes() {
        let schemes = ColorSchemeRegistry.shared.schemes
        XCTAssertGreaterThanOrEqual(schemes.count, 100, "Should bundle 190+ Tabby community color schemes")
        let def = ColorSchemeRegistry.shared.scheme(named: "Tabby Default")
        XCTAssertEqual(def.name, "Tabby Default")
        XCTAssertEqual(def.colors.count, 16)
        XCTAssertTrue(def.isDark)
    }

    func testVTParserTextColorsAndCursorMovement() {
        let buffer = TerminalBuffer(cols: 40, rows: 10)
        let parser = VTParser(buffer: buffer)

        // Write TrueColor red text + bold + reset
        parser.feed(Data("\u{1B}[1;38;2;255;100;50mHello\u{1B}[0m World".utf8))

        let line0 = buffer.absoluteLine(at: 0)!
        XCTAssertEqual(line0.plainText, "Hello World")
        XCTAssertEqual(line0.cells[0].fg, .rgb(255, 100, 50))
        XCTAssertTrue(line0.cells[0].attributes.contains(.bold))
        XCTAssertEqual(line0.cells[6].fg, .defaultColor)
        XCTAssertFalse(line0.cells[6].attributes.contains(.bold))

        // Cursor movement (CUP row 3, col 5 -> 0-indexed 2, 4)
        parser.feed(Data("\u{1B}[3;5HXYZ".utf8))
        XCTAssertEqual(buffer.cursorRow, 2)
        XCTAssertEqual(buffer.cursorCol, 7)
        XCTAssertEqual(buffer.absoluteLine(at: 2)!.cells[4].character, "X")
        XCTAssertEqual(buffer.absoluteLine(at: 2)!.cells[6].character, "Z")
    }

    func testVTParserCJKWideCharacters() {
        let buffer = TerminalBuffer(cols: 20, rows: 5)
        let parser = VTParser(buffer: buffer)
        parser.feed(Data("你好A".utf8))

        let line = buffer.absoluteLine(at: 0)!
        XCTAssertEqual(line.cells[0].character, "你")
        XCTAssertTrue(line.cells[0].attributes.contains(.wideChar))
        XCTAssertTrue(line.cells[1].attributes.contains(.wideContinuation))
        XCTAssertEqual(line.cells[2].character, "好")
        XCTAssertTrue(line.cells[2].attributes.contains(.wideChar))
        XCTAssertTrue(line.cells[3].attributes.contains(.wideContinuation))
        XCTAssertEqual(line.cells[4].character, "A")
        XCTAssertEqual(buffer.cursorCol, 5)
    }

    func testVTParserAlternateScreenAndOSC() {
        let buffer = TerminalBuffer(cols: 40, rows: 10)
        let parser = VTParser(buffer: buffer)

        var capturedTitle = ""
        var capturedCWD = ""
        parser.onTitleChange = { capturedTitle = $0 }
        parser.onCWDChange = { capturedCWD = $0 }

        parser.feed(Data("PrimaryText\u{1B}]0;MyTabTitle\u{07}\u{1B}]7;file://mac/Users/test\u{07}".utf8))
        XCTAssertEqual(capturedTitle, "MyTabTitle")
        XCTAssertEqual(capturedCWD, "/Users/test")

        // Enter alternate screen
        parser.feed(Data("\u{1B}[?1049hAltScreen".utf8))
        XCTAssertTrue(buffer.isUsingAlternateScreen)
        XCTAssertEqual(buffer.absoluteLine(at: 0)!.plainText, "AltScreen")

        // Exit alternate screen -> primary restored
        parser.feed(Data("\u{1B}[?1049l".utf8))
        XCTAssertFalse(buffer.isUsingAlternateScreen)
        XCTAssertEqual(buffer.absoluteLine(at: 0)!.plainText, "PrimaryText")
    }

    func testBufferSearchAndSelection() {
        let buffer = TerminalBuffer(cols: 40, rows: 5)
        let parser = VTParser(buffer: buffer)
        parser.feed(Data("alpha beta gamma\r\nbeta delta BETA".utf8))

        let matches = buffer.search(query: "beta", caseSensitive: false, isRegex: false)
        XCTAssertEqual(matches.count, 3)

        buffer.selection = TerminalSelection(
            start: TerminalPoint(row: 0, col: 6),
            end: TerminalPoint(row: 0, col: 9)
        )
        XCTAssertEqual(buffer.selectedText(), "beta")
    }

    func testSplitLayoutEngine() {
        let p1 = UUID()
        let p2 = UUID()
        let p3 = UUID()

        var tree = SplitNode.leaf(paneID: p1)
        tree = tree.splitting(paneID: p1, direction: .right, newPaneID: p2)
        tree = tree.splitting(paneID: p2, direction: .bottom, newPaneID: p3)

        XCTAssertEqual(tree.paneCount, 3)
        XCTAssertEqual(tree.neighbor(of: p1, direction: .right), p2)
        XCTAssertEqual(tree.neighbor(of: p2, direction: .bottom), p3)
        XCTAssertEqual(tree.neighbor(of: p3, direction: .top), p2)

        let afterClose = tree.removing(paneID: p2)!
        XCTAssertEqual(afterClose.paneCount, 2)
        XCTAssertEqual(Set(afterClose.allPaneIDs), Set([p1, p3]))
    }

    func testSSHConfigParser() {
        let sample = """
        Host prod-api
            HostName 10.0.1.42
            User deploy
            Port 2222
            IdentityFile ~/.ssh/id_ed25519
            ProxyJump bastion
            ForwardAgent yes
            LocalForward 8080 127.0.0.1:80

        Host *
            ServerAliveInterval 60
        """
        let profiles = SSHConfigParser.parse(content: sample)
        XCTAssertEqual(profiles.count, 1)
        let p = profiles[0]
        XCTAssertEqual(p.sshOptions?.host, "10.0.1.42")
        XCTAssertEqual(p.sshOptions?.user, "deploy")
        XCTAssertEqual(p.sshOptions?.port, 2222)
        XCTAssertEqual(p.sshOptions?.jumpHost, "bastion")
        XCTAssertEqual(p.sshOptions?.agentForward, true)
        XCTAssertEqual(p.sshOptions?.forwardedPorts.count, 1)
    }

    @MainActor
    func testVaultEncryptionRoundTrip() throws {
        let tmpFile = FileManager.default.temporaryDirectory
            .appendingPathComponent("test-vault-\(UUID().uuidString).enc.json")
        defer { try? FileManager.default.removeItem(at: tmpFile) }

        let vault = VaultService(vaultFileURL: tmpFile)
        try vault.enable(passphrase: "super-secret-master")
        try vault.addOrUpdateSecret(type: "ssh:password", key: "root@10.0.0.1:22", value: "p@ssw0rd!")
        vault.lock()

        XCTAssertFalse(vault.isUnlocked)
        XCTAssertNil(vault.getSecret(type: "ssh:password", key: "root@10.0.0.1:22"))

        XCTAssertThrowsError(try vault.unlock(passphrase: "wrong-passphrase"))

        try vault.unlock(passphrase: "super-secret-master")
        XCTAssertEqual(vault.getSecret(type: "ssh:password", key: "root@10.0.0.1:22"), "p@ssw0rd!")
    }

    func testLinkifierDetectsURLs() {
        let links = Linkifier.detectLinks(in: "Visit https://github.com/Eugeny/tabby for details.")
        XCTAssertEqual(links.count, 1)
        XCTAssertEqual(links[0].targetURL.absoluteString, "https://github.com/Eugeny/tabby")
    }

    func testLocalPTYSessionExecution() {
        let exp = expectation(description: "PTY produces output")
        let profile = Profile(
            type: .local,
            name: "Test Echo",
            localOptions: LocalProfileOptions(command: "/bin/sh", args: ["-c", "echo TABBY_SWIFT_PTY_OK"])
        )
        let session = LocalPTYSession(profile: profile)
        var collected = ""
        session.onData = { data in
            if let str = String(data: data, encoding: .utf8) {
                collected += str
                if collected.contains("TABBY_SWIFT_PTY_OK") {
                    exp.fulfill()
                }
            }
        }
        session.start(cols: 80, rows: 24)
        wait(for: [exp], timeout: 5.0)
        session.close()
    }
}
