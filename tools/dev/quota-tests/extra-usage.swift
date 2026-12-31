// Tests of the account's extra usage amounts (ClaudeQuotaAccountFetcher.parse).

import Foundation
import os

/// The app's logger, for the code under test.
enum ClaudeIslandModel {
    static let logger = Logger(subsystem: "quota-tests", category: "tests")
}

@main
enum ExtraUsageTests {
    static func main() {
        var failures = 0
        func equal(_ name: String, _ got: [Double?], _ want: [Double?]) {
            guard got != want else { return }
            failures += 1
            print("FAIL \(name): got \(got), want \(want)")
        }
        /// Used, limit and percentage, from the endpoint's own numbers.
        func amounts(used: String, limit: String, currency: String) -> [Double?] {
            let json = #"{"extra_usage":{"is_enabled":true,"used_credits":\#(used),"monthly_limit":\#(limit),"utilization":null,"currency":\#(currency)}}"#
            let extra = ClaudeQuotaAccountFetcher.parse(Data(json.utf8), fetchedAt: Date())?.extra
            return [extra?.usedDollars, extra?.limitDollars, extra?.usedPercentage]
        }

        equal("dollars come in cents", amounts(used: "1240", limit: "5000", currency: #""USD""#), [12.4, 50, 24.8])
        equal("no currency is dollars", amounts(used: "1240", limit: "5000", currency: "null"), [12.4, 50, 24.8])
        equal("yen have no smaller unit", amounts(used: "1240", limit: "5000", currency: #""JPY""#), [1240, 5000, 24.8])
        equal("lower case", amounts(used: "1240", limit: "5000", currency: #""jpy""#), [1240, 5000, 24.8])
        equal("three decimals", amounts(used: "12500", limit: "50000", currency: #""KWD""#), [12.5, 50, 25])
        // macOS shows forints without decimals, but ISO 4217 gives them two.
        equal("forints", amounts(used: "124000", limit: "500000", currency: #""HUF""#), [1240, 5000, 24.8])
        equal("no limit", amounts(used: "1240", limit: "null", currency: #""USD""#), [12.4, nil, nil])

        print(failures == 0 ? "extra usage: all passed" : "extra usage: \(failures) failed")
        exit(failures == 0 ? 0 : 1)
    }
}
