// Forel - A native macOS file-automation app
// Copyright (C) 2026  Lab421
//
// This program is free software: you can redistribute it and/or modify
// it under the terms of the GNU General Public License as published by
// the Free Software Foundation, either version 3 of the License, or
// (at your option) any later version.
//
// This program is distributed in the hope that it will be useful,
// but WITHOUT ANY WARRANTY; without even the implied warranty of
// MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
// GNU General Public License for more details.
//
// You should have received a copy of the GNU General Public License
// along with this program.  If not, see <https://www.gnu.org/licenses/>.

import Foundation
import Testing
@testable import ForelCore

@Suite struct PhotoFilenameIndexTests {
    /// A stand-in for the Photos library that records which assets are read.
    private final class Library {
        var assets: [(id: String, modified: Date?, filenames: [String])]
        var reads: [String] = []
        let index = PhotoFilenameIndex()

        init(_ assets: [(id: String, modified: Date?, filenames: [String])]) { self.assets = assets }

        func find(_ filename: String) -> [String] {
            reads = []
            return index.positions(named: filename, in: assets.map { .init(id: $0.id, modified: $0.modified) }) {
                reads.append(assets[$0].id)
                return assets[$0].filenames
            }.map { assets[$0].id }
        }
    }

    private let day = Date(timeIntervalSince1970: 0)

    @Test func readsEachAssetOnceAndFindsEveryMatch() {
        let library = Library([("a", day, ["1.jpg"]), ("b", nil, ["2.jpg", "2.mov"]), ("c", day, ["1.jpg"])])
        #expect(library.find("1.jpg") == ["a", "c"])
        #expect(library.reads == ["a", "b", "c"])
        #expect(library.find("2.mov") == ["b"])
        #expect(library.find("3.jpg").isEmpty)
        #expect(library.reads.isEmpty)
    }

    @Test func readsOnlyAddedAssets() {
        let library = Library([("a", day, ["1.jpg"])])
        #expect(library.find("2.jpg").isEmpty)
        library.assets.insert(("b", day, ["2.jpg"]), at: 0)
        #expect(library.find("2.jpg") == ["b"])
        #expect(library.reads == ["b"])
        #expect(library.find("1.jpg") == ["a"])
    }

    @Test func forgetsDeletedAssets() {
        let library = Library([("a", day, ["1.jpg"]), ("b", day, ["2.jpg"])])
        #expect(library.find("1.jpg") == ["a"])
        library.assets.removeFirst()
        #expect(library.find("1.jpg").isEmpty)
        #expect(library.find("2.jpg") == ["b"])
        #expect(library.reads.isEmpty)
    }

    @Test func readsModifiedAssetsAgain() {
        let library = Library([("a", day, ["1.jpg"])])
        #expect(library.find("1.jpg") == ["a"])
        library.assets[0] = ("a", day.addingTimeInterval(1), ["2.jpg"])
        #expect(library.find("1.jpg").isEmpty)
        #expect(library.reads == ["a"])
        #expect(library.find("2.jpg") == ["a"])
    }

    @Test func readsAssetsWithoutAFilenameAgain() {
        let library = Library([("a", day, [])])
        #expect(library.find("1.jpg").isEmpty)
        library.assets[0].filenames = ["1.jpg"]
        #expect(library.find("1.jpg") == ["a"])
    }
}
