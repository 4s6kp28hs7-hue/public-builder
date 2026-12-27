// swift-tools-version: 5.9
import PackageDescription
// Prova MCPClient.swift, MCPAuth.swift e MathText.swift su un Mac (run.sh copia i file dell'app in Sources/mcptest)
let package = Package(name: "mcptest", platforms: [.macOS(.v14)],
                      dependencies: [.package(url: "https://github.com/mgriebling/SwiftMath", exact: "1.8.1")],
                      targets: [.executableTarget(name: "mcptest", dependencies: [.product(name: "SwiftMath", package: "SwiftMath")])])
