import AppKit
import SwiftUI

/// Shared palette for the fast review window and the build workspace.
enum PromptAidTheme {
    static let canvas = Color(red:33/255,green:31/255,blue:38/255)
    static let surface = Color(red:45/255,green:41/255,blue:51/255)
    static let field = Color(red:38/255,green:35/255,blue:44/255)
    static let purple = Color(red:168/255,green:149/255,blue:184/255)
    static let text = Color(red:242/255,green:237/255,blue:245/255)
    static let muted = Color(red:190/255,green:181/255,blue:197/255)
    static let border = Color(red:75/255,green:66/255,blue:79/255)
    static let fieldBorder = Color(red:120/255,green:107/255,blue:131/255)
    static let gold = Color(red:217/255,green:182/255,blue:113/255)
    static let tangerine = Color(red:230/255,green:160/255,blue:106/255)
    static let window = NSColor(srgbRed:33/255,green:31/255,blue:38/255,alpha:1)
}

struct PromptAidField: ViewModifier {
    func body(content: Content) -> some View {
        content.scrollContentBackground(.hidden).padding(8)
            .background(PromptAidTheme.field,in:RoundedRectangle(cornerRadius:8))
            .overlay(RoundedRectangle(cornerRadius:8).stroke(PromptAidTheme.fieldBorder,lineWidth:1))
    }
}
