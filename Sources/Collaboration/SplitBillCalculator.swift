import Foundation
import CoreContracts

/// Pure fixed-point, integer-conserving calculator for Budgely's 4 Split Bill modes.
///
/// Every allocation uses strictly `Int64` minor units and exact `Decimal` ratios with zero
/// `Double`/`Float` arithmetic. All successful allocations satisfy:
/// `SUM(result.values) == totalMinor` (or `grandTotalMinor` for itemized receipt splits).
public enum SplitBillCalculator: Sendable {
    // MARK: - Equal Split

    /// Splits `totalMinor` equally across `participantIDs` with deterministic remainder distribution.
    ///
    /// Example: `totalMinor = 100_000` across 3 participants produces `[33_334, 33_333, 33_333]`,
    /// conserving `SUM == 100_000` without ever losing a single minor unit.
    /// When `remainderRecipientID` is provided, remainder units start at that participant and
    /// proceed deterministically in input order.
    public static func equal(
        totalMinor: Int64,
        participantIDs: [UUID],
        remainderRecipientID: UUID? = nil
    ) throws -> [UUID: Int64] {
        guard totalMinor > 0 else {
            throw CollabError.invalidTotalAmount
        }
        guard !participantIDs.isEmpty else {
            throw CollabError.emptyParticipants
        }

        var seen = Set<UUID>()
        seen.reserveCapacity(participantIDs.count)
        for id in participantIDs {
            guard seen.insert(id).inserted else {
                throw CollabError.invalidParticipantShare("Duplicate participant ID: \(id)")
            }
        }

        let orderedIDs: [UUID]
        if let recipientID = remainderRecipientID {
            guard let recipientIndex = participantIDs.firstIndex(of: recipientID) else {
                throw CollabError.missingParticipant(recipientID)
            }
            var reordered: [UUID] = []
            reordered.reserveCapacity(participantIDs.count)
            reordered.append(participantIDs[recipientIndex])
            for (index, id) in participantIDs.enumerated() where index != recipientIndex {
                reordered.append(id)
            }
            orderedIDs = reordered
        } else {
            orderedIDs = participantIDs
        }

        guard let divisor = Int64(exactly: orderedIDs.count), divisor > 0 else {
            throw CollabError.arithmeticOverflow
        }

        let (base, remainder) = totalMinor.quotientAndRemainder(dividingBy: divisor)
        guard let remainderCount = Int(exactly: remainder),
              remainderCount >= 0,
              remainderCount < orderedIDs.count else {
            throw CollabError.arithmeticOverflow
        }

        var result: [UUID: Int64] = [:]
        result.reserveCapacity(orderedIDs.count)

        for (index, id) in orderedIDs.enumerated() {
            if index < remainderCount {
                let (bumped, overflow) = base.addingReportingOverflow(1)
                guard !overflow else {
                    throw CollabError.arithmeticOverflow
                }
                result[id] = bumped
            } else {
                result[id] = base
            }
        }

        return result
    }

    // MARK: - Exact Split

    /// Validates and returns explicit per-participant shares ensuring non-negative values,
    /// unique participant IDs, overflow safety, and strict `SUM(shares) == totalMinor`.
    public static func exact(
        totalMinor: Int64,
        shares: [(participantID: UUID, amountMinor: Int64)]
    ) throws -> [UUID: Int64] {
        guard totalMinor > 0 else {
            throw CollabError.invalidTotalAmount
        }
        guard !shares.isEmpty else {
            throw CollabError.emptyParticipants
        }

        var result: [UUID: Int64] = [:]
        result.reserveCapacity(shares.count)

        var runningSum: Int64 = 0
        for share in shares {
            guard result[share.participantID] == nil else {
                throw CollabError.invalidParticipantShare("Duplicate participant ID: \(share.participantID)")
            }
            guard share.amountMinor >= 0 else {
                throw CollabError.invalidParticipantShare("Share amount must be non-negative.")
            }
            let (nextSum, overflow) = runningSum.addingReportingOverflow(share.amountMinor)
            guard !overflow else {
                throw CollabError.arithmeticOverflow
            }
            runningSum = nextSum
            result[share.participantID] = share.amountMinor
        }

        guard runningSum == totalMinor else {
            throw CollabError.invalidParticipantShare(
                "Exact shares sum (\(runningSum)) must equal total (\(totalMinor))."
            )
        }

        return result
    }

    // MARK: - Percentage Split

    /// Allocates `totalMinor` by percentage using exact `Decimal` largest-remainder distribution.
    ///
    /// Strictly requires `SUM(percentages) == 100` (otherwise throws `CollabError.invalidPercentageSum`)
    /// and conserves `SUM(result.values) == totalMinor`.
    public static func percent(
        totalMinor: Int64,
        percentages: [(participantID: UUID, percent: Decimal)],
        remainderRecipientID: UUID? = nil
    ) throws -> [UUID: Int64] {
        guard totalMinor > 0 else {
            throw CollabError.invalidTotalAmount
        }
        guard !percentages.isEmpty else {
            throw CollabError.emptyParticipants
        }

        var seen = Set<UUID>()
        seen.reserveCapacity(percentages.count)
        var weights: [Decimal] = []
        weights.reserveCapacity(percentages.count)
        var totalPercent = Decimal(0)
        var preferredIndex: Int?

        for (index, entry) in percentages.enumerated() {
            guard seen.insert(entry.participantID).inserted else {
                throw CollabError.invalidParticipantShare("Duplicate participant ID: \(entry.participantID)")
            }
            guard !entry.percent.isNaN, entry.percent >= 0 else {
                throw CollabError.invalidParticipantShare("Percentages must be valid non-negative numbers.")
            }
            if entry.participantID == remainderRecipientID {
                preferredIndex = index
            }
            weights.append(entry.percent)
            totalPercent += entry.percent
        }

        if let recipientID = remainderRecipientID, preferredIndex == nil {
            throw CollabError.missingParticipant(recipientID)
        }

        guard totalPercent == Decimal(100) else {
            throw CollabError.invalidPercentageSum(totalPercent)
        }

        let allocated = try allocateLargestRemainder(
            totalMinor: totalMinor,
            weights: weights,
            weightSum: Decimal(100),
            preferredIndex: preferredIndex
        )

        var result: [UUID: Int64] = [:]
        result.reserveCapacity(percentages.count)
        for (index, entry) in percentages.enumerated() {
            result[entry.participantID] = allocated[index]
        }
        return result
    }

    // MARK: - Itemized Receipt Split

    /// Computes itemized shares from OCR receipt line items and participant assignments,
    /// prorating `taxMinor` (e.g. PPN 11%), `serviceChargeMinor`, and `discountMinor` proportionally
    /// via exact `Decimal` largest-remainder distribution.
    ///
    /// Guarantees `SUM(result.values) == grandTotalMinor` where:
    /// `grandTotalMinor = SUM(lineItems.lineTotalMinor) + taxMinor + serviceChargeMinor - discountMinor`.
    public static func itemized(
        lineItems: [CapturedReceiptLineItem],
        assignments: [ItemizedAssignment],
        taxMinor: Int64 = 0,
        serviceChargeMinor: Int64 = 0,
        discountMinor: Int64 = 0,
        participantIDs: [UUID],
        remainderRecipientID: UUID? = nil
    ) throws -> [UUID: Int64] {
        guard !participantIDs.isEmpty else {
            throw CollabError.emptyParticipants
        }
        guard !lineItems.isEmpty else {
            throw CollabError.invalidTotalAmount
        }
        guard taxMinor >= 0, serviceChargeMinor >= 0, discountMinor >= 0 else {
            throw CollabError.invalidTotalAmount
        }

        var validParticipants = Set<UUID>()
        validParticipants.reserveCapacity(participantIDs.count)
        var preferredIndex: Int?

        for (index, pid) in participantIDs.enumerated() {
            guard validParticipants.insert(pid).inserted else {
                throw CollabError.invalidParticipantShare("Duplicate participant ID: \(pid)")
            }
            if pid == remainderRecipientID {
                preferredIndex = index
            }
        }

        if let recipientID = remainderRecipientID, preferredIndex == nil {
            throw CollabError.missingParticipant(recipientID)
        }

        var lineItemIDs = Set<UUID>()
        lineItemIDs.reserveCapacity(lineItems.count)
        for item in lineItems {
            guard lineItemIDs.insert(item.id).inserted else {
                throw CollabError.invalidParticipantShare("Duplicate line item ID: \(item.id)")
            }
            guard item.lineTotalMinor >= 0 else {
                throw CollabError.invalidTotalAmount
            }
        }

        var assignmentByItemID: [UUID: [UUID]] = [:]
        assignmentByItemID.reserveCapacity(assignments.count)
        for assignment in assignments {
            guard lineItemIDs.contains(assignment.lineItemID) else {
                throw CollabError.invalidParticipantShare(
                    "Assignment references unknown line item ID: \(assignment.lineItemID)"
                )
            }
            guard assignmentByItemID[assignment.lineItemID] == nil else {
                throw CollabError.invalidParticipantShare(
                    "Duplicate assignment for line item ID: \(assignment.lineItemID)"
                )
            }
            assignmentByItemID[assignment.lineItemID] = assignment.participantIDs
        }

        var subtotals: [UUID: Int64] = Dictionary(uniqueKeysWithValues: participantIDs.map { ($0, 0) })
        var subtotalSumMinor: Int64 = 0

        for item in lineItems {
            guard let assignedIDs = assignmentByItemID[item.id], !assignedIDs.isEmpty else {
                throw CollabError.unassignedLineItem(item.id)
            }

            var itemSeen = Set<UUID>()
            for pid in assignedIDs {
                guard validParticipants.contains(pid) else {
                    throw CollabError.missingParticipant(pid)
                }
                guard itemSeen.insert(pid).inserted else {
                    throw CollabError.invalidParticipantShare(
                        "Duplicate participant \(pid) in line item \(item.id) assignment."
                    )
                }
            }

            let (nextSubtotalSum, sumOverflow) = subtotalSumMinor.addingReportingOverflow(item.lineTotalMinor)
            guard !sumOverflow else {
                throw CollabError.arithmeticOverflow
            }
            subtotalSumMinor = nextSubtotalSum

            if item.lineTotalMinor == 0 {
                continue
            }

            let itemRecipient: UUID? = {
                guard let preferred = remainderRecipientID, itemSeen.contains(preferred) else {
                    return nil
                }
                return preferred
            }()

            let itemShares = try equal(
                totalMinor: item.lineTotalMinor,
                participantIDs: assignedIDs,
                remainderRecipientID: itemRecipient
            )

            for (pid, shareMinor) in itemShares {
                let current = subtotals[pid] ?? 0
                let (updated, overflow) = current.addingReportingOverflow(shareMinor)
                guard !overflow else {
                    throw CollabError.arithmeticOverflow
                }
                subtotals[pid] = updated
            }
        }

        guard subtotalSumMinor > 0 else {
            throw CollabError.invalidTotalAmount
        }

        let (withTax, overflow1) = subtotalSumMinor.addingReportingOverflow(taxMinor)
        guard !overflow1 else {
            throw CollabError.arithmeticOverflow
        }
        let (withService, overflow2) = withTax.addingReportingOverflow(serviceChargeMinor)
        guard !overflow2 else {
            throw CollabError.arithmeticOverflow
        }
        let (grandTotalMinor, overflow3) = withService.subtractingReportingOverflow(discountMinor)
        guard !overflow3 else {
            throw CollabError.arithmeticOverflow
        }
        guard grandTotalMinor > 0 else {
            throw CollabError.invalidTotalAmount
        }

        let weights = participantIDs.map { Decimal(subtotals[$0] ?? 0) }
        let allocated = try allocateLargestRemainder(
            totalMinor: grandTotalMinor,
            weights: weights,
            weightSum: Decimal(subtotalSumMinor),
            preferredIndex: preferredIndex
        )

        var result: [UUID: Int64] = [:]
        result.reserveCapacity(participantIDs.count)
        for (index, pid) in participantIDs.enumerated() {
            result[pid] = allocated[index]
        }
        return result
    }

    // MARK: - Private Exact Helpers

    /// Distributes `totalMinor` proportionally across non-negative `weights` using the
    /// largest-remainder method with exact `Decimal` math and deterministic tie-breaking.
    private static func allocateLargestRemainder(
        totalMinor: Int64,
        weights: [Decimal],
        weightSum: Decimal,
        preferredIndex: Int?
    ) throws -> [Int64] {
        guard totalMinor > 0, weightSum > 0, !weights.isEmpty else {
            throw CollabError.invalidTotalAmount
        }

        let totalDecimal = Decimal(totalMinor)
        var floors: [Int64] = []
        floors.reserveCapacity(weights.count)

        var remainders: [(index: Int, fraction: Decimal)] = []
        remainders.reserveCapacity(weights.count)

        var floorSum: Int64 = 0
        for (index, weight) in weights.enumerated() {
            var exact = (totalDecimal * weight) / weightSum
            guard !exact.isNaN, exact >= 0 else {
                throw CollabError.arithmeticOverflow
            }

            var floored = Decimal()
            NSDecimalRound(&floored, &exact, 0, .down)
            let floorInt = try decimalIntegerToInt64(floored)
            let (nextSum, overflow) = floorSum.addingReportingOverflow(floorInt)
            guard !overflow else {
                throw CollabError.arithmeticOverflow
            }
            floorSum = nextSum

            floors.append(floorInt)
            remainders.append((index: index, fraction: exact - floored))
        }

        let (leftover, overflow) = totalMinor.subtractingReportingOverflow(floorSum)
        guard !overflow, leftover >= 0 else {
            throw CollabError.arithmeticOverflow
        }

        if leftover > 0 {
            let ranked = remainders.sorted { lhs, rhs in
                if lhs.fraction != rhs.fraction {
                    return lhs.fraction > rhs.fraction
                }
                if let preferred = preferredIndex, lhs.index != rhs.index {
                    if lhs.index == preferred { return true }
                    if rhs.index == preferred { return false }
                }
                return lhs.index < rhs.index
            }

            guard let countToBump = Int(exactly: leftover),
                  countToBump >= 0,
                  countToBump <= ranked.count else {
                throw CollabError.arithmeticOverflow
            }

            for step in 0..<countToBump {
                let targetIndex = ranked[step].index
                let (bumped, bumpOverflow) = floors[targetIndex].addingReportingOverflow(1)
                guard !bumpOverflow else {
                    throw CollabError.arithmeticOverflow
                }
                floors[targetIndex] = bumped
            }
        }

        return floors
    }

    private static func decimalIntegerToInt64(_ value: Decimal) throws -> Int64 {
        guard !value.isNaN else {
            throw CollabError.arithmeticOverflow
        }
        guard value >= Decimal(Int64.min) && value <= Decimal(Int64.max) else {
            throw CollabError.arithmeticOverflow
        }

        var copy = value
        let raw = NSDecimalString(&copy, nil)
        let integerPart: String
        if let dot = raw.firstIndex(of: ".") {
            let fraction = raw[raw.index(after: dot)...]
            guard fraction.allSatisfy({ $0 == "0" }) else {
                throw CollabError.arithmeticOverflow
            }
            integerPart = String(raw[..<dot])
        } else {
            integerPart = raw
        }

        guard let result = Int64(integerPart) else {
            throw CollabError.arithmeticOverflow
        }
        return result
    }
}
