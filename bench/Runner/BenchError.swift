enum BenchError: Error {
    case timedOut(String)
    case badResult(String)
}
