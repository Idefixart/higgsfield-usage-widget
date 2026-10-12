import Foundation

/// Net credit figures derived from the transaction history.
///
/// The API reports four actions: `spend` (a generation), `refund` (a failed
/// generation paid back), `deduct` (a manual charge) and `grant` (credits
/// added). Counting spends alone overstates usage — refunds are common for
/// video models — so everything here works on net consumption.
public enum Metrics {
    public static func consumption(of tx: Transaction) -> Double {
        switch tx.action {
        case "spend", "deduct": return abs(tx.credits)
        case "refund": return -abs(tx.credits)
        default: return 0
        }
    }

    /// Net consumption at or after `since`, never below zero: a refund whose
    /// spend fell before the window must not read as negative usage.
    public static func netSpend(_ txs: [Transaction], since: Date) -> Double {
        let total = txs.reduce(0.0) { sum, tx in
            guard let d = tx.date, d >= since else { return sum }
            return sum + consumption(of: tx)
        }
        return max(0, total)
    }

    public static func spentToday(_ txs: [Transaction], now: Date = Date(),
                                  calendar: Calendar = .current) -> Double {
        netSpend(txs, since: calendar.startOfDay(for: now))
    }

    public static func spentLastWeek(_ txs: [Transaction], now: Date = Date()) -> Double {
        netSpend(txs, since: now.addingTimeInterval(-7 * 86400))
    }

    /// Days the balance lasts at the past week's net rate. A history shorter
    /// than a week is averaged over the days it actually covers (at least
    /// one), so a fresh install does not under-report the rate sevenfold.
    /// Nil when nothing was spent, since no rate means no estimate.
    public static func runwayDays(credits: Double, transactions txs: [Transaction],
                                  now: Date = Date()) -> Double? {
        let covered = Aggregation.coverage(txs, now: now)?.days ?? 0
        let span = max(1, min(7, covered))
        let rate = spentLastWeek(txs, now: now) / span
        guard rate > 0 else { return nil }
        return max(0, credits) / rate
    }

    /// Share of the balance left since the most recent top-up. The balance
    /// right after a grant is today's credits plus everything consumed since;
    /// without any grant in the history, the highest balance on record stands
    /// in. With neither, there is nothing to measure against: full ring.
    public static func ringFraction(credits: Double, transactions txs: [Transaction],
                                    balances: [BalancePoint], now: Date = Date()) -> Double {
        let reference: Double
        if let lastGrant = txs.filter({ $0.action == "grant" }).compactMap(\.date).max() {
            reference = credits + netSpend(txs, since: lastGrant)
        } else {
            reference = (balances.map(\.credits) + [credits]).max() ?? credits
        }
        guard reference > 0 else { return credits > 0 ? 1 : 0 }
        return min(1, max(0, credits / reference))
    }
}
