// swift-tools-version: 6.0
import PackageDescription

// The app and the host contracts exercise the same production libraries.
let calculations = Target.Dependency.product(name: "SitekeeperCalc", package: "Core")

let package = Package(
    name: "SitekeeperCalculationValidation",
    platforms: [.macOS(.v14)],
    dependencies: [.package(path: "Sources/Shared/Core")],
    targets: [
        .target(
            name: "ThumbnailCacheCore",
            path: "Sources/Shared/Services/Storage/CacheCore"
        ),
        .target(
            name: "BackupWorkflowCore",
            path: "Sources/Features/Profile/Backups/Workflow"
        ),
        .testTarget(
            name: "WidgetModelContractTests",
            dependencies: [.product(name: "SitekeeperModel", package: "Core")],
            path: "HostTests/WidgetModel"
        ),
        .testTarget(
            name: "ExistingUnitConverterTests",
            dependencies: [calculations],
            path: "Tests/UnitConversion"
        ),
        .testTarget(
            name: "UnitConversionContractTests",
            dependencies: [calculations],
            path: "HostTests/UnitConversion"
        ),
        .testTarget(
            name: "SlopeHeightContractTests",
            dependencies: [calculations],
            path: "HostTests/SlopeHeight"
        ),
        .testTarget(
            name: "BackupImportWorkflowTests",
            dependencies: ["BackupWorkflowCore"],
            path: "HostTests/BackupWorkflow"
        ),
        .testTarget(
            name: "ThumbnailCacheTests",
            dependencies: ["ThumbnailCacheCore"],
            path: "HostTests/ThumbnailCache"
        ),
        .testTarget(
            name: "ThumbnailImageBenchmarks",
            dependencies: ["ThumbnailCacheCore"],
            path: "HostTests/ThumbnailBenchmarks"
        ),
        .testTarget(
            name: "ThumbnailHostMemoryTests",
            dependencies: ["ThumbnailCacheCore"],
            path: "HostTests/ThumbnailMemory"
        )
    ],
    swiftLanguageModes: [.v5]
)
