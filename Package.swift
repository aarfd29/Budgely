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
        .testTarget(
            name: "LedgerTests",
            dependencies: ["CoreContracts", "BudgelyLedger", "BudgelyBudgets"],
            path: "Tests/LedgerTests"
        ),
    ]
)
