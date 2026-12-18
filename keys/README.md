# ProjectUI test signing key

`testkey.jks` is the committed, non-secret key used to re-sign patched APKs and to
identify the custom platform signature in `module/patches/oneui9/framework-signature/`.

| Field | Value |
|-------|-------|
| Keystore | `testkey.jks` (JKS) |
| Store / key password | `projectui` |
| Alias | `projectui` |
| Certificate | `testkey.x509.pem` (DER: `testkey.der`) |
| Certificate SHA-256 | `a85497471c73874be762eeced48c362ae833fdc5ad17fdbcff6e5749d0b48e7f` |

The framework patch embeds the DER hex of `testkey.der`. `make test` checks that
the embedded bytes still match this file.
