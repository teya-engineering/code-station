import Foundation

// Where one reviewer has got to on a plan, an answer or a design.
enum ReviewLaneState: Equatable {
    case running
    case finished(String)
    case failed(String)
}
