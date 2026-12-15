// swift-tools-version:5.10
// Desk: kristoffergt.com on the Mac desktop (the calendar under the icons,
// sticky notes). Built into Desk.app by make_app.sh.
import PackageDescription

let package = Package(
    name: "Desk",
    platforms: [.macOS(.v14)],
    dependencies: [
        // Updates: checks kristoffergt.com/desk/appcast.xml and installs a newer Desk.
        .package(url: "https://github.com/sparkle-project/Sparkle", exact: "2.11.0")
    ],
    targets: [
        .executableTarget(
            name: "Desk",
            dependencies: [.product(name: "Sparkle", package: "Sparkle")],
            path: "Sources/Desk"
            // make_app.sh copies Sparkle.framework into Desk.app/Contents/Frameworks
            // and adds that folder to the binary's rpath.
        )
    ]
)
