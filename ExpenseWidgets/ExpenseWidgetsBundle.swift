import SwiftUI
import WidgetKit

@main
struct ExpenseWidgetsBundle: WidgetBundle {
    var body: some Widget {
        MonthlySpendSmallWidget()
        MonthlyCategoriesMediumWidget()
        ScanReceiptWidget()
    }
}
