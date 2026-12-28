/// Lower-cased runs of letters and digits, used by the in-memory search.
func searchWords(_ text: String) -> Set<String> {
    Set(text.lowercased().split { !($0.isLetter || $0.isNumber) }.map(String.init))
}
