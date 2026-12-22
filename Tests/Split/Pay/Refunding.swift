// An internal protocol refining Core's public one, whose file imports Foundation publicly: the internal mock's
// members don't make the mocks import Foundation publicly.
import CuckooSplitCore

protocol Refunding: ItemStore {
    func refund(_ item: Item)
}
