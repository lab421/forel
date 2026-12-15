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

/// The number of a Size condition as the editor stores it: ASCII digits and
/// at most one dot ("1.5"), which the engine reads whatever the language.
public enum SizeValue {
    /// What the user typed, ready to store. A dot is always the decimal
    /// point, as it always was. A comma is one only where the region writes
    /// decimals with it ("1,5" in German or French); elsewhere it separates
    /// thousands ("1,000") and is left out.
    public static func storedNumber(_ typed: String, decimalSeparator: String) -> String {
        let commaIsDecimal = decimalSeparator == ","
        var result = ""
        for character in typed {
            if character.isASCII, character.isNumber {
                result.append(character)
            } else if character == "." || (character == "," && commaIsDecimal), !result.contains(".") {
                result.append(".")
            }
        }
        return result
    }
}
