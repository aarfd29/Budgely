// swift-tools-version: 6.0

import PackageDescription

let package = Package(
    name: "Budgely",
    platforms: [
        .iOS(.v17),
        .macOS(.v14),
    ],
    products: [
        .library(
            name: "BudgelyCore",
            targets: ["CoreContracts", "BudgelyLedger", "BudgelyBudgets"]
        ),
        .library(
            name: "BudgelySyncKit",
            targets: ["BudgelySecurity", "BudgelyPersistence", "BudgelySync"]
        ),
        .library(
            name: "BudgelyUI",
            targets: [
                "BudgelyDesignSystem",
                "BudgelyMotion3D",
                "BudgelyCharts",
                "BudgelyComponents",
                "BudgelyFeatures",
                "BudgelyAppShell",
            ]
        ),
        .library(
            name: "BudgelyCaptureCollab",
            targets: [
                "BudgelyCaptureAI",
                "BudgelyCaptureIntents",
                "BudgelyShareExtension",
                "BudgelyCollaboration",
            ]
        ),
        .library(
            name: "BudgelyExportsWidgets",
            targets: [
                "BudgelyExports",
                "BudgelyWidgets",
                "BudgelyWidgetIntents",
            ]
        ),
    ],
    targets: [
        .target(
            name: "CoreContracts",
            path: "Sources/CoreContracts"
        ),
        .target(
            name: "BudgelyLedger",
            dependencies: ["CoreContracts"],
            path: "Sources/Ledger"
        ),
        .target(
            name: "BudgelyBudgets",
            dependencies: ["CoreContracts", "BudgelyLedger"],
            path: "Sources/Domain/Budgets"
        ),
        .target(
            name: "BudgelySecurity",
            dependencies: ["CoreContracts"],
            path: "Sources/Security"
        ),
        .target(
            name: "BudgelyPersistence",
            dependencies: ["CoreContracts", "BudgelyLedger"],
            path: "Sources/Persistence"
        ),
        .target(
            name: "BudgelySync",
            dependencies: ["CoreContracts", "BudgelyLedger", "BudgelyPersistence", "BudgelySecurity"],
            path: "Sources/Sync"
        ),
        .target(
            name: "BudgelyCaptureAI",
            dependencies: ["CoreContracts", "BudgelyLedger", "BudgelyPersistence"],
            path: "Sources/CaptureAI"
        ),
        .target(
            name: "BudgelyCaptureIntents",
            dependencies: ["CoreContracts", "BudgelyCaptureAI"],
            path: "Sources/AppIntents/Capture"
        ),
        .target(
            name: "BudgelyShareExtension",
            dependencies: ["CoreContracts", "BudgelyCaptureAI"],
            path: "Sources/ShareExtension"
        ),
        .target(
            name: "BudgelyCollaboration",
            dependencies: ["CoreContracts", "BudgelyLedger", "BudgelyPersistence"],
            path: "Sources/Collaboration"
        ),
        .target(
            name: "BudgelyDesignSystem",
            dependencies: ["CoreContracts"],
            path: "Sources/DesignSystem"
        ),
        .target(
            name: "BudgelyMotion3D",
            dependencies: ["CoreContracts"],
            path: "Sources/Motion3D"
        ),
        .target(
            name: "BudgelyCharts",
            dependencies: ["CoreContracts", "BudgelyLedger"],
            path: "Sources/Charts"
        ),
        .target(
            name: "BudgelyComponents",
            dependencies: ["CoreContracts", "BudgelyMotion3D"],
            path: "Sources/Components"
        ),
        .target(
            name: "BudgelyExports",
            dependencies: ["CoreContracts", "BudgelyLedger", "BudgelyBudgets", "BudgelyDesignSystem"],
            path: "Sources/Exports"
        ),
        .target(
            name: "BudgelyWidgets",
            dependencies: ["CoreContracts", "BudgelyLedger", "BudgelyBudgets", "BudgelyDesignSystem", "BudgelyMotion3D"],
            path: "Sources/Widgets"
        ),
        .target(
            name: "BudgelyWidgetIntents",
            dependencies: ["CoreContracts", "BudgelyLedger", "BudgelyPersistence", "BudgelyWidgets"],
            path: "Sources/AppIntents/Widgets"
        ),
        .target(
            name: "BudgelyFeatures",
            dependencies: [
                "CoreContracts",
                "BudgelyLedger",
                "BudgelyBudgets",
                "BudgelySecurity",
                "BudgelyPersistence",
                "BudgelySync",
                "BudgelyCaptureAI",
                "BudgelyCaptureIntents",
                "BudgelyCollaboration",
                "BudgelyExports",
                "BudgelyWidgets",
                "BudgelyWidgetIntents",
                "BudgelyDesignSystem",
                "BudgelyMotion3D",
                "BudgelyCharts",
                "BudgelyComponents",
            ],
            path: "Sources/Features"
        ),
        .target(
            name: "BudgelyAppShell",
            dependencies: [
                "CoreContracts",
                "BudgelyLedger",
                "BudgelyBudgets",
                "BudgelySecurity",
                "BudgelyPersistence",
                "BudgelySync",
                "BudgelyDesignSystem",
                "BudgelyMotion3D",
                "BudgelyCharts",
                "BudgelyComponents",
                "BudgelyFeatures",
            ],
            path: "Sources/AppShell"
        ),
        .testTarget(
            name: "LedgerTests",
            dependencies: ["CoreContracts", "BudgelyLedger", "BudgelyBudgets"],
            path: "Tests/LedgerTests"
        ),
        .testTarget(
            name: "SyncSecurityTests",
            dependencies: ["CoreContracts", "BudgelyLedger", "BudgelySecurity", "BudgelyPersistence", "BudgelySync"],
            path: "Tests/SyncSecurityTests"
        ),
        .testTarget(
            name: "CaptureAITests",
            dependencies: [
                "CoreContracts",
                "BudgelyLedger",
                "BudgelyPersistence",
                "BudgelyCaptureAI",
                "BudgelyCaptureIntents",
                "BudgelyShareExtension",
            ],
            path: "Tests/CaptureAITests"
        ),
        .testTarget(
            name: "CollabWidgetsTests",
            dependencies: [
                "CoreContracts",
                "BudgelyLedger",
                "BudgelyPersistence",
                "BudgelyCollaboration",
                "BudgelyExports",
                "BudgelyWidgets",
                "BudgelyWidgetIntents",
            ],
            path: "Tests/CollabWidgetsTests"
        ),
        .testTarget(
            name: "FeatureMotionTests",
            dependencies: [
                "CoreContracts",
                "BudgelyLedger",
                "BudgelyBudgets",
                "BudgelySecurity",
                "BudgelyPersistence",
                "BudgelySync",
                "BudgelyCaptureAI",
                "BudgelyCaptureIntents",
                "BudgelyCollaboration",
                "BudgelyExports",
                "BudgelyWidgets",
                "BudgelyWidgetIntents",
                "BudgelyDesignSystem",
                "BudgelyMotion3D",
                "BudgelyCharts",
                "BudgelyComponents",
                "BudgelyFeatures",
                "BudgelyAppShell",
            ],
            path: "Tests/FeatureMotionTests"
        ),
    ]
)
