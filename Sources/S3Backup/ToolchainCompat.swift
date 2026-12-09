import SwiftUI

/// `@State` is a SwiftUI macro in the macOS 27 SDK, and its plugin (SwiftUIMacros)
/// ships only with Xcode, not with the Command Line Tools. Using the `State`
/// property wrapper through this alias skips the macro, so the app builds with
/// either toolchain and behaves the same. With Xcode installed, every `@ViewState`
/// can go back to `@State` and this file can be deleted.
typealias ViewState<Value> = SwiftUI.State<Value>
