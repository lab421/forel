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
import Darwin

/// The mark macOS puts on the screenshots and screen recordings it saves,
/// whatever the system language or the file's name. Read from the file's
/// extended attribute, so it doesn't wait for Spotlight indexing.
enum ScreenCapture {
    static let xattrName = "com.apple.metadata:kMDItemIsScreenCapture"

    /// No attribute means not a screenshot. Errors or invalid data stay
    /// unknown, so negative conditions cannot match unreadable metadata.
    static func isScreenshot(_ path: String) -> Bool? {
        let size = getxattr(path, xattrName, nil, 0, 0, 0)
        if size < 0 { return errno == ENOATTR ? false : nil }
        guard size > 0 else { return nil }
        var buffer = [UInt8](repeating: 0, count: size)
        let count = getxattr(path, xattrName, &buffer, size, 0, 0)
        guard count > 0 else { return nil }
        let data = Data(buffer.prefix(count))
        // A property-list boolean; some macOS versions store the number 1.
        let value = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil)
        if let flag = value as? Bool { return flag }
        if let number = value as? NSNumber { return number.boolValue }
        return nil
    }

    /// Marks `path` the way macOS does. For tests.
    static func mark(_ path: String, _ isScreenshot: Bool = true) throws {
        let data = try PropertyListSerialization.data(fromPropertyList: isScreenshot, format: .binary, options: 0)
        let result = data.withUnsafeBytes { setxattr(path, xattrName, $0.baseAddress, data.count, 0, 0) }
        guard result == 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
    }
}
