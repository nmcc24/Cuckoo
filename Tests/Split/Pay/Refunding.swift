// An internal protocol refining Core's public one, whose mock repeats the inherited members from Core's file.
import CuckooSplitCore

protocol Refunding: ItemStore {
    func refund(_ item: Item)
}
