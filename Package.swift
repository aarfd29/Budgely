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
    ]
)
