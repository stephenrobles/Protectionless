import AppKit

/// Puts windows above the area around the camera.
///
/// On a MacBook that shows activities around its camera, macOS draws them on a layer of their own, over every normal
/// window whatever its level. The only way over that is a space with a higher absolute level. The window server calls
/// for that are private, so they are looked up by name, and without them the windows simply stay where they are.
enum TopLayer {
    private typealias Connection = @convention(c) () -> Int32
    private typealias Create = @convention(c) (Int32, Int32, CFDictionary?) -> UInt64
    private typealias SetLevel = @convention(c) (Int32, UInt64, Int32) -> Int32
    private typealias Show = @convention(c) (Int32, CFArray) -> Int32
    private typealias Change = @convention(c) (Int32, CFArray, CFArray) -> Int32

    private static let skyLight = dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", RTLD_LAZY)

    private static func call<T>(_ name: String, as type: T.Type) -> T? {
        guard let skyLight, let symbol = dlsym(skyLight, name) else { return nil }
        return unsafeBitCast(symbol, to: type)
    }

    private static let connection: Int32? = call("SLSMainConnectionID", as: Connection.self)?()

    private static let space: UInt64? = {
        guard let connection, let create = call("SLSSpaceCreate", as: Create.self),
              let setLevel = call("SLSSpaceSetAbsoluteLevel", as: SetLevel.self),
              let show = call("SLSShowSpaces", as: Show.self) else { return nil }
        let space = create(connection, 1, nil)
        guard space != 0 else { return nil }
        _ = setLevel(connection, space, .max)
        _ = show(connection, [NSNumber(value: space)] as CFArray)
        return space
    }()

    static func raise(_ windows: [NSWindow]) { change(windows, with: "SLSAddWindowsToSpaces") }
    static func lower(_ windows: [NSWindow]) { change(windows, with: "SLSRemoveWindowsFromSpaces") }

    private static func change(_ windows: [NSWindow], with name: String) {
        guard let connection, let space, let call = call(name, as: Change.self) else { return }
        _ = call(connection, windows.map { NSNumber(value: $0.windowNumber) } as CFArray, [NSNumber(value: space)] as CFArray)
    }
}
