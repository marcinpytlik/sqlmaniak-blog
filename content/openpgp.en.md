---
title: "OpenPGP Public Key"
description: "Verify my signatures and encrypt documents for me."
slug: "openpgp"
draft: false
---

My OpenPGP public certificate lets you verify files I have signed and encrypt documents intended for me.

## Download certificate

[Download SQLManiak-public.asc](/keys/SQLManiak-public.asc)

## Primary key fingerprint

```text
5F7EADADCDC14E7F4E5652382B3E8BED5FCC2DDD
```

Before use, confirm the entire fingerprint through an independent trusted channel, for example by speaking with me. Downloading from this site alone does not establish the owner's identity.

## Certificate details

| Property | Value |
|---|---|
| Owner | Marcin Pytlik (SQLManiak) |
| Algorithm | RSA-4096 |
| Expiration | 19 November 2029 |
| Signing | `9165A2C635972474ACA9E80CDB0BD5FE27701F9D` |
| Encryption | `068B39483A2ED525080C2D4099411351B85CA17B` |

SHA-256 of this published file version:

```text
ABE7705D70B9E8B7270771AE4831303B2957F0EB08561C8806621378B7ADEF6F
```

The checksum checks file consistency, not identity independently.

## Import the certificate

In Kleopatra, select **Import**, choose the downloaded file and check the fingerprint in the certificate details. Do not assign ultimate trust merely because the certificate was downloaded from the Internet.

```powershell
gpg --show-keys --with-fingerprint --with-subkey-fingerprint SQLManiak-public.asc
gpg --import SQLManiak-public.asc
```

## Verify a signed document

If you receive `Report.pdf` and `Report.pdf.sig` from me, save both in the same directory. In Kleopatra select **Decrypt/Verify**, choose the signature and, if prompted, the original file. Check signature validity and signer identity. Do not accept a document as verified if verification fails.

```powershell
gpg --verify Report.pdf.sig Report.pdf
```

## Send me a confidential document

In Kleopatra choose **Sign/Encrypt**, select encryption for others and choose my verified certificate. Disable password encryption; optionally sign with your own key and add yourself as a recipient if you need to decrypt a copy. Send only the encrypted file, not the original.

```powershell
gpg --recipient 5F7EADADCDC14E7F4E5652382B3E8BED5FCC2DDD --output Report.pdf.gpg --encrypt Report.pdf
```

An OpenPGP signature is not an embedded PDF signature or, by itself, a qualified electronic signature. If in doubt, [contact me](/en/contact/).
