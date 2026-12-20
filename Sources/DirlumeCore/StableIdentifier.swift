// Copyright (c) 2026 Convexio GmbH
// SPDX-License-Identifier: MIT

import CryptoKit
import Foundation

extension UUID {
    /// Deterministic identifier: the first 128 bits of SHA-256(`data`), laid out as a UUID.
    public init(stableHashOf data: Data) {
        let digest = Array(SHA256.hash(data: data))
        self.init(
            uuid: (
                digest[0], digest[1], digest[2], digest[3], digest[4], digest[5], digest[6], digest[7], digest[8],
                digest[9], digest[10], digest[11], digest[12], digest[13], digest[14], digest[15]
            ))
    }
}
