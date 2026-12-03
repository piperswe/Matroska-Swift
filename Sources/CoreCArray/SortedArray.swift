extension Array {
    /// Insertion point of the first element that is not ordered before the key.
    public func lowerBound(of key: Element, by precedes: (Element, Element) -> Bool) -> Int {
        var lower = 0, upper = count
        while lower < upper {
            let middle = lower + (upper - lower) / 2
            if precedes(self[middle], key) { lower = middle + 1 } else { upper = middle }
        }
        return lower
    }
}
