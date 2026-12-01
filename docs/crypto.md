# Folder encryption

This document describes how the Vertep app encrypts folders end to end: the keys, how each
key protects the next, and every byte format. The `CryptoCore` package
(`Packages/CryptoCore`) implements it, and `docs/crypto-vectors.json` holds a test vector for
each format.

A server that stores these folders sees only the bytes below. It cannot read a folder's
titles, and it cannot tell a folder of 3 titles from a folder of 30. A fork that runs its own
server gets the same guarantee, because the client does all the encryption.

**Scope.** This document describes the client side only: what the client computes and what
it sends or stores. It does not describe how a server stores these bytes or who may read
them.

## Conventions

- `‖` joins byte strings in the order written.
- Every integer is unsigned and big-endian (most significant byte first). `u32` is 4 bytes.
- A string in quotes, such as `"vertep/folder/v1"`, is its UTF-8 bytes, with no length
  prefix and no terminating zero.
- A folder id is a UUID, as its 16 bytes in the order of its text form:
  `6F1C2A3B-4D5E-4F60-8172-93A4B5C6D7E8` is the bytes `6f 1c 2a 3b … d7 e8`.
- All cryptography is Apple's CryptoKit. AES-GCM uses a 256-bit key, a 12-byte random
  nonce and a 16-byte tag. A sealed AES-GCM value is written `nonce ‖ ciphertext ‖ tag`,
  which is CryptoKit's `AES.GCM.SealedBox.combined`.

## Keys

| Key | Size | What it is for |
|---|---|---|
| Account key (AK) | 256 bits, with a `u32` version `ak_version` | Wraps the person's folder keys and identity key. It stays on the person's devices and in their iCloud Keychain. |
| Folder key (FK) | 256 bits, with a `u32` version `key_version` per folder | Seals one folder. A new version replaces it, for example after a member leaves. |
| Identity key (IK) | an X25519 key pair | Other people wrap folder keys for its public key, to share a folder with this person. |
| Recovery key | 128 bits | Wraps the account key, so that the person can get it back on a new device. The person writes it down; it is never stored by the app. |

Each key protects the next:

```
recovery key ──wraps──▶ account key ──wraps──▶ folder key ──seals──▶ folder
                                     └─wraps──▶ identity private key

member's identity public key ──HPKE auth mode, sharer's identity key──▶ folder key, for that member
```

The server stores only wrapped keys and envelopes. It stores no key that opens anything.

## Domains

Every format binds its own domain string, in its associated data or in its HPKE info, so
that bytes of one kind never open as another kind, even under the same key.

| Domain | Format |
|---|---|
| `"vertep/folder/v1"` | Folder envelope |
| `"vertep/fk-wrap/v1"` | Folder key wrapped by the account key |
| `"vertep/ik-wrap/v1"` | Identity private key wrapped by the account key |
| `"vertep/ak-wrap/v1"` | Account key wrapped by the recovery key |
| `"vertep/fk-share/v1"` | Folder key wrapped for a member with HPKE |

## Folder envelope

A folder is a JSON document. Its envelope is:

```
envelope = 0x01 ‖ u32(key_version) ‖ nonce ‖ ciphertext ‖ tag
```

| Bytes | Field |
|---|---|
| 1 | Format version, `0x01`. |
| 4 | `key_version`: the version of the folder key that sealed it. |
| 12 | AES-GCM nonce. |
| n | Ciphertext, as long as the plaintext. |
| 16 | AES-GCM tag. |

The key is the folder key. The associated data is:

```
aad = "vertep/folder/v1" ‖ folder_id (16 bytes) ‖ u32(key_version)
```

The plaintext is:

```
plaintext = u32(length) ‖ compressed ‖ zero bytes
```

- `compressed` is the folder's JSON compressed with raw DEFLATE (RFC 1951): no zlib or gzip
  header and no checksum. This is Foundation's `.zlib` compression algorithm.
- `length` is the length of `compressed` in bytes.
- The zero bytes pad the plaintext so that the whole envelope is the smallest multiple of
  4096 bytes that holds it. The envelope adds 33 bytes to the plaintext (5 of header, 12 of
  nonce and 16 of tag), so one block holds up to 4059 bytes of compressed JSON.

To seal, a client takes a new random nonce for every envelope.

To open, a client:

1. checks that the envelope is a multiple of 4096 bytes and at least 4096 bytes long;
2. checks that the first byte is `0x01`;
3. reads `key_version` and takes the folder key of that version;
4. opens AES-GCM with the associated data above, which binds the folder id and the key
   version. Another key, another folder id, another key version or any changed byte fails
   here;
5. reads `length`, checks that every byte after `compressed` is zero, and decompresses.

## Key wraps

A wrap seals a key with another key. Every wrap is a fixed size.

### Folder key by the account key

```
wrapped = nonce ‖ ciphertext ‖ tag        (12 + 32 + 16 = 60 bytes)
```

AES-GCM with the account key, over the 32 bytes of the folder key, with:

```
aad = "vertep/fk-wrap/v1" ‖ folder_id (16 bytes) ‖ u32(key_version)
```

`key_version` is the version of the wrapped folder key. The wrap is stored with the
folder id and the key version, and opens only with both.

### Identity private key by the account key

```
wrapped = nonce ‖ ciphertext ‖ tag        (60 bytes)
```

AES-GCM with the account key, over the 32 bytes of the X25519 private key (its raw
representation), with:

```
aad = "vertep/ik-wrap/v1"
```

The identity public key is not secret and is stored as its 32 raw bytes.

### Account key by the recovery key

```
wrap_key = HKDF-SHA256(ikm = recovery key (16 bytes), salt = empty,
                       info = "vertep/ak-wrap/v1", length = 32)
wrapped  = nonce ‖ ciphertext ‖ tag       (60 bytes)
```

AES-GCM with `wrap_key`, over the 32 bytes of the account key, with:

```
aad = "vertep/ak-wrap/v1" ‖ u32(ak_version)
```

The wrap is stored with `ak_version`, and opens only with it.

### Folder key for a member

To share a folder, a member (the sharer) wraps its folder key for another member's identity
public key with HPKE (RFC 9180) in auth mode, with the ciphersuite DHKEM(X25519,
HKDF-SHA256), HKDF-SHA256 and ChaCha20-Poly1305 (CryptoKit's
`Curve25519_SHA256_ChachaPoly`). The sender key is the sharer's identity private key:

```
info    = "vertep/fk-share/v1" ‖ folder_id (16 bytes) ‖ u32(key_version)
wrapped = enc ‖ ciphertext ‖ tag          (32 + 32 + 16 = 80 bytes)
```

`enc` is the 32-byte encapsulated key (the ephemeral X25519 public key). The plaintext is
the 32 bytes of the folder key, sealed as the first and only message of the HPKE context,
with empty associated data. Only the private key of the member's identity key opens it.

The auth mode authenticates the sender. To open the wrap, the member gives the identity
public key of the sharer it expects, and a wrap sealed with any other identity key fails
to open. So a server that hands over a wrap cannot make one of its own: it does not hold
the sharer's identity private key. How the member gets and checks the sharer's identity
public key is outside this format.

## Recovery key

The recovery key is 16 random bytes. The person sees it as 28 characters in 7 groups of 4:

```
XXXX-XXXX-XXXX-XXXX-XXXX-XXXX-XXXX
```

The alphabet is Crockford's base32, where each character has a value from 0 to 31:

```
0123456789ABCDEFGHJKMNPQRSTVWXYZ
```

**Encoding.**

1. Read the 128 bits as one bit string, first byte first, and append 2 zero bits: 130 bits.
2. Cut it into 26 groups of 5 bits. Each group is one character's value.
3. Compute the checksum of those 26 values `v[1] … v[26]`:
   `c = (1 × v[1] + 2 × v[2] + … + 26 × v[26]) mod 1021`.
4. Append 2 characters for `c`: the value `c div 32`, then `c mod 32`.
5. Write the 28 characters in upper case, in groups of 4 joined by `-`.

Because 1021 is a prime larger than 31 and every position has its own weight, changing any
one character, or swapping two neighbouring characters that differ, always changes the
checksum.

**Parsing.** A client:

1. ignores every `-`, and reads letters in either case;
2. reads `O` as `0`, and `I` and `L` as `1`;
3. rejects any other character outside the alphabet, and any text that is not 28 characters
   long;
4. checks the checksum, and rejects a mismatch as a bad checksum **before any decryption**;
5. rejects a key whose 2 appended bits are not zero, then decodes the 16 bytes.

A bad checksum means the person typed the key wrong. The client says so and decrypts
nothing.

## Keys on the device

The app keeps the account key and the identity private key in the Keychain, as generic
password items:

| Item | Value |
|---|---|
| Account key | `u32(ak_version) ‖ key (32 bytes)` |
| Identity private key | its 32 raw bytes |

By default both items are synchronizable, so iCloud Keychain carries them to the person's
other devices, and readable after the first unlock since the device started
(`kSecAttrAccessibleAfterFirstUnlock`). A device-only option stores them with
`kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly` and not synchronizable, so they stay on
this device and are not restored to another device from a backup. The option holds for
one device, not for the account: deleting a synchronizable item deletes it on every device
of the Apple ID, so a device-only store never deletes one. It saves and deletes only its own
device-only item. Both items follow the
same option: the account key opens the identity key's wrap, so a copy of the identity key
exposes nothing that a copy of the account key does not.

Because a device-only store keeps the synchronizable item, a store can find both a
device-only and a synchronizable item for one key. It then reads the account key with the higher `ak_version`, and the item of its own kind when
the versions are equal. The identity private key has no version, so a store reads the
identity key item of its own kind, and the other kind only when it has none.

## Test vectors

`docs/crypto-vectors.json` holds vectors for the folder envelope and for each wrap. Every
byte string in it is lower-case hex, every key and nonce in it is synthetic, and every
vector gives the intermediate values too: the associated data, the HPKE info and the
recovery `wrap_key`.

The `CryptoCore` tests open every vector and seal it again from its inputs, with the
vector's nonce, to the same bytes. CryptoKit's HPKE always makes a new ephemeral key, so the
tests seal the share vector with their own RFC 9180 code (AuthEncap and the key schedule in
auth mode), the vector's `ephemeralPrivateKey` and its `sharerPrivateKey`, and open it with
CryptoKit.

The envelope vectors hold the folder's JSON before compression. A DEFLATE compressor other
than Foundation's may compress the same JSON to other bytes. That envelope is still valid
and opens the same way, but it is not byte for byte the vector.

To write the file again from the fixed inputs:

```sh
VERTEP_WRITE_CRYPTO_VECTORS=1 swift test --package-path Packages/CryptoCore --filter writeVectors
```
