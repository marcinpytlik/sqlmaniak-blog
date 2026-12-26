---
title: "Klucz publiczny OpenPGP"
description: "Weryfikacja moich podpisów i szyfrowanie dokumentów dla mnie."
slug: "openpgp"
draft: false
---

Mój certyfikat publiczny OpenPGP pozwala zweryfikować podpisane przeze mnie pliki oraz zaszyfrować dokumenty przeznaczone dla mnie.

## Pobierz certyfikat

[Pobierz SQLManiak-public.asc](/keys/SQLManiak-public.asc)

## Odcisk klucza głównego (fingerprint)

```text
5F7EADADCDC14E7F4E5652382B3E8BED5FCC2DDD
```

Przed użyciem potwierdź cały fingerprint niezależnym, zaufanym kanałem, np. podczas rozmowy ze mną. Samo pobranie z witryny nie dowodzi tożsamości właściciela.

## Parametry certyfikatu

| Parametr | Wartość |
|---|---|
| Właściciel | Marcin Pytlik (SQLManiak) |
| Algorytm | RSA-4096 |
| Ważność | 19.11.2029 |
| Signing | `9165A2C635972474ACA9E80CDB0BD5FE27701F9D` |
| Encryption | `068B39483A2ED525080C2D4099411351B85CA17B` |

SHA-256 pliku opublikowanego w tej wersji:

```text
ABE7705D70B9E8B7270771AE4831303B2957F0EB08561C8806621378B7ADEF6F
```

Suma kontrolna służy sprawdzeniu zgodności pliku, nie zastępuje niezależnego potwierdzenia tożsamości.

## Import certyfikatu

W Kleopatrze wybierz **Zaimportuj**, wskaż pobrany plik i sprawdź fingerprint w szczegółach certyfikatu. Nie ustawiaj całkowitego zaufania tylko dlatego, że certyfikat został pobrany z Internetu.

```powershell
gpg --show-keys --with-fingerprint --with-subkey-fingerprint SQLManiak-public.asc
gpg --import SQLManiak-public.asc
```

## Weryfikacja podpisanego dokumentu

Jeśli otrzymasz ode mnie `Raport.pdf` i `Raport.pdf.sig`, zapisz oba w jednym katalogu. W Kleopatrze wybierz **Odszyfruj/sprawdź**, wskaż podpis i w razie potrzeby oryginał. Sprawdź poprawność podpisu oraz tożsamość podpisującego. Przy błędzie nie uznawaj dokumentu za zweryfikowany.

```powershell
gpg --verify Raport.pdf.sig Raport.pdf
```

## Jak przesłać mi poufny dokument

W Kleopatrze wybierz **Podpisz/zaszyfruj**, zaznacz szyfrowanie dla innych i wybierz mój zweryfikowany certyfikat. Wyłącz szyfrowanie hasłem; opcjonalnie podpisz własnym kluczem i dodaj siebie jako odbiorcę, jeśli chcesz móc odszyfrować kopię. Wyślij tylko plik zaszyfrowany, nie oryginał.

```powershell
gpg --recipient 5F7EADADCDC14E7F4E5652382B3E8BED5FCC2DDD --output Raport.pdf.gpg --encrypt Raport.pdf
```

Podpis OpenPGP nie jest podpisem osadzonym w PDF ani sam w sobie podpisem kwalifikowanym. W razie wątpliwości skontaktuj się ze mną przez [Kontakt](/contact/).
