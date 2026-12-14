// swift-tools-version:5.10
// Desk: kristoffergt.com on the Mac desktop (the calendar under the icons,
// sticky notes). Built into Desk.app by make_app.sh.
import PackageDescription

let package = Package(
    name: "Desk",
    platforms: [.macOS(.v14)],
    targets: [
        .executableTarget(name: "Desk", path: "Sources/Desk")
    ]
)
