import Foundation
import Observation

/// Whether the traveller is a Discount Den member, set in Settings. Without a membership its
/// fares are hidden, and what the pass saves is measured against the standard fare.
@Observable
final class DiscountDen {
    static let shared = DiscountDen()
    static let key = "hasDiscountDen"

    var isMember: Bool {
        didSet { UserDefaults.standard.set(isMember, forKey: DiscountDen.key) }
    }

    private init() {
        // On until said otherwise, as the fares were shown before there was a setting.
        isMember = UserDefaults.standard.object(forKey: DiscountDen.key) as? Bool ?? true
    }
}
