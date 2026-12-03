import SwiftUI

/// Newer SDKs make `@State` a macro whose plugin only ships with Xcode.
/// Using the underlying property-wrapper struct via a typealias lets Ping build with just the Command Line Tools.
typealias ViewState = SwiftUI.State
