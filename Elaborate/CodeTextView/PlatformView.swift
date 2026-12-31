//
//  PlatformView.swift
//  elaborate
//
//  Created by Brandon Roehl on 3/16/25.
//

import SwiftUI

#if os(macOS)
typealias OSView = NSView
typealias OSFont = NSFont
typealias OSColor = NSColor
#else
typealias OSView = UIView
typealias OSFont = UIFont
typealias OSColor = UIColor
#endif

#if os(macOS)
nonisolated(unsafe) let OSMonoFont: NSFont = {
    let size = NSFont.systemFontSize
    return NSFont.monospacedSystemFont(ofSize: size, weight: .regular)
}()
#else
let OSMonoFont: UIFont = {
    let size = UIFont.systemFontSize
    return UIFont.monospacedSystemFont(ofSize: size, weight: .regular)
}()
#endif

extension OSColor {
    /// The color behind editable text
    static var textBackgroundColorCompat: OSColor {
#if os(macOS)
        return .textBackgroundColor
#else
        return .systemBackground
#endif
    }

	static var textFallbackColor: OSColor {
#if os(macOS)
		return NSColor.textColor
#else
        return UIColor.label
#endif
	}
}
