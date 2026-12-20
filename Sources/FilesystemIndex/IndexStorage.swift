// Copyright (c) 2026 Convexio GmbH
// SPDX-License-Identifier: MIT

import DirlumeCore
import Foundation

public struct GenerationStorage: Sendable, Identifiable {
    public var session: ScanSession
    public var snapshotBytes: Int64
    public var pinned: Bool
    public var id: Int64 { session.id }
}
public struct IndexStorage: Sendable {
    public var catalogBytes: Int64
    public var snapshotBytes: Int64
    public var generations: [GenerationStorage]
    public var totalBytes: Int64 { catalogBytes + snapshotBytes }
}
