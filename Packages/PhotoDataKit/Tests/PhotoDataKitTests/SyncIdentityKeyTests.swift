import Testing
@testable import PhotoDataKit

@Test func recordKeyPrefersCloudIdentifier() {
    #expect(SyncIdentityKey.recordKey(for: IdentityEvidence(cloudIdentifier: "c1", contentFingerprint: "fp", pixelWidth: 10, pixelHeight: 10)) == "cloud:c1")
}

@Test func recordKeyFallsBackToFingerprintAndSize() {
    #expect(SyncIdentityKey.recordKey(for: IdentityEvidence(contentFingerprint: "abc", pixelWidth: 100, pixelHeight: 80)) == "fp:abc:100x80")
}

@Test func recordKeyNilWhenInsufficient() {
    #expect(SyncIdentityKey.recordKey(for: IdentityEvidence()) == nil)
}

@Test func tagKeyNormalizes() {
    #expect(SyncIdentityKey.tagKey(name: "  旅行  ") == "tag:旅行")
}
