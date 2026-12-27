extension RenameBatch {
    /// この変更を打ち消す変更。取り消しと、取り消しのやり直しに使う。
    public var inverted: RenameBatch {
        RenameBatch(moves: moves.reversed().map { Move(from: $0.to, to: $0.from) }, count: count,
                    finalPaths: Dictionary(finalPaths.map { ($1, $0) }, uniquingKeysWith: { a, _ in a }))
    }
}
