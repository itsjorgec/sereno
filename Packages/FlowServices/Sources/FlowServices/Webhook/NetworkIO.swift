// NetworkIO — async wrappers over Network.framework callbacks for the Webhook listener (ADR 0018, ADR 0026 §3).
//
// Every callback converts what it receives into a value type before it resumes a continuation or hops into the
// `WebhookServer` actor, so no framework state crosses an isolation boundary (ADR 0017).

import Foundation
import Network

/// One read from a connection.
enum ReceivedChunk: Sendable, Hashable {
    case data(Data)
    /// The peer closed its side, the read failed, or the connection was cancelled.
    case end
}

/// The listener states the server acts on.
enum ListenerEvent: Sendable, Hashable {
    case ready
    case failed(String)
    case cancelled
    case other

    init(_ state: NWListener.State) {
        switch state {
        case .ready: self = .ready
        case let .failed(error), let .waiting(error): self = .failed(error.localizedDescription)
        case .cancelled: self = .cancelled
        default: self = .other
        }
    }
}

extension NWConnection {
    /// Reads up to 64 KB; cancelling the calling task cancels the connection, which ends the read.
    func receiveChunk() async -> ReceivedChunk {
        await withTaskCancellationHandler {
            await withCheckedContinuation { (continuation: CheckedContinuation<ReceivedChunk, Never>) in
                receive(minimumIncompleteLength: 1, maximumLength: 64 << 10) { data, _, _, error in
                    if let data, !data.isEmpty, error == nil {
                        continuation.resume(returning: .data(data))
                    } else {
                        continuation.resume(returning: .end)
                    }
                }
            }
        } onCancel: {
            cancel()
        }
    }

    /// Sends `data` as the final message (closing the write side) and waits until the stack has taken it.
    func sendFinal(_ data: Data) async {
        await withTaskCancellationHandler {
            await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                send(
                    content: data,
                    contentContext: .finalMessage,
                    isComplete: true,
                    completion: .contentProcessed { _ in
                        continuation.resume()
                    }
                )
            }
        } onCancel: {
            cancel()
        }
    }
}
