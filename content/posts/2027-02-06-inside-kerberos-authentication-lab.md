---
title: "Inside Kerberos #10 — Laboratorium uwierzytelniania"
date: 2027-02-06T08:00:00+01:00
draft: false
translationKey: "inside-kerberos-authentication-lab"
description: "Inside Kerberos #10 — Laboratorium uwierzytelniania"
categories: ["Inside Kerberos", "SQL Server"]
tags: ["Kerberos", "ASP.NET Core", "SQL Server 2022", "SqlClient", "Connection Pooling"]
---

## 1. Cel laboratorium

Po dziewięciu odcinkach sprawdzamy, co rzeczywiście widzi SQL Server 2022. Aplikacja ASP.NET Core 10 z Microsoft.Data.SqlClient udostępnia trzy profile: sql, service i delegate. Kod znajduje się w katalogu [AuthenticationLab](https://github.com/marcinpytlik/SQLManiak/tree/master/labs/InsideKerberos/AuthenticationLab). To izolowane laboratorium, nie produkt do wdrożenia.

![Architektura laboratorium](/images/inside-kerberos/10-lab.svg)

## 2. Trzy profile

| Profil | Kontekst otwarcia | Oczekiwany login | Oczekiwany auth_scheme |
|---|---|---|---|
| sql | Login SQL | AppSqlLogin10 | SQL |
| service | Proces A | FIRMA\aplikacja | KERBEROS |
| delegate | Token użytkownika | FIRMA\marcin | KERBEROS |

W trybie lokalnym dostępny jest tylko profil sql i wyłącznie na loopback. W trybie domenowym wszystkie endpointy wymagają Windows Authentication przez Negotiate. Wymagany jest Windows, poprawny SPN i dla delegate skuteczna delegacja. Wyniki są oczekiwane, nie zmierzone. NTLM może wystąpić w profilu service zależnie od konfiguracji. Protocol Transition, RBCD i Entra nie są zaimplementowane jako profile; wymagają odrębnych środowisk.

## 3. Przygotowanie bazy

Na izolowanej instancji uruchom setup/01-CreateLab.sql przez sqlcmd z -b. Skrypt tworzy KerberosAuthLab10, dbo.Probe i rolę LabReader. Utwórz dedykowane loginy i mapuj je do roli; nigdy nie używaj sa. Wymagany jest certyfikat SQL z zaufanym łańcuchem i poprawną nazwą. SQL Authentication wymaga Mixed Mode. Szczegóły konfiguracji sekretu w README aplikacji.

```sql
USE KerberosAuthLab10;
CREATE USER [AppSqlLogin10] FOR LOGIN [AppSqlLogin10];
ALTER ROLE LabReader ADD MEMBER [AppSqlLogin10];
```

Powyższe polecenia wymagają wcześniej utworzonego dedykowanego loginu. Rola ma SELECT i jawny DENY INSERT, UPDATE, DELETE na dbo.Probe.

## 4. Uruchomienie aplikacji

Z katalogu AuthenticationLab, po ustawieniu ConnectionStrings__Sql zgodnie z README:

```powershell
dotnet build
dotnet run --no-build --no-launch-profile --urls http://localhost:5080
```

Otwórz http://localhost:5080. Wybierz sql i wykonaj probe. Przełącz pooling. Aplikacja nie przyjmuje dowolnego SQL ani connection stringa od klienta. Sekret w środowisku procesu jest dopuszczalny w izolowanym labie, lecz nie zastępuje magazynu sekretów w produkcji.

## 5. Tryb domenowy

Na Windows A uruchom proces jako FIRMA\aplikacja, ustaw Lab__DomainMode=true oraz ConnectionStrings__Windows z Integrated Security=True. Skonfiguruj HTTPS z zaufanym certyfikatem, HTTP SPN dla rzeczywistego akceptora i SQL SPN MSSQLSvc/SQLB.firma.pl:1313 na właściwym koncie usługi. Mapuj konto aplikacji i wyznaczonego użytkownika lub grupę do LabReader. Klasyczne KCD skonfiguruj wyłącznie do docelowego SPN według odcinka 8. Ogranicz dostęp do labu do uprawnionych użytkowników. Nie używaj niesprawdzonego reverse proxy dla Negotiate.

Profil delegate wykonuje otwarcie, zapytanie i Dispose wewnątrz WindowsIdentity.RunImpersonatedAsync. Bez poprawnego tokenu lub skutecznej delegacji połączenie może się nie udać. Nie osłabiaj polityk chroniących konta.

## 6. Co obserwujemy?

```sql
SELECT ORIGINAL_LOGIN() AS OriginalLogin, SUSER_SNAME() AS SecurityContext,
       CONNECTIONPROPERTY('auth_scheme') AS AuthScheme,
       SESSION_CONTEXT(N'BusinessUser') AS BusinessUser;
```

Aplikacja zwraca także tożsamość żądania, procesu i wykonania, poziom impersonacji, SPID, ClientConnectionId, czas otwarcia, liczbę wierszy i CanInsert. BusinessUser jest ustawiany parametryzowanym poleceniem po każdym logicznym otwarciu; w lokalnym trybie anonimowym pozostaje NULL. Nie jest dowodem uwierzytelnienia SQL. CanInsert jest sprawdzeniem uprawnień, a nie próbą zapisu.

## 7. Connection Pooling

Każdy probe otwiera i zwalnia trzy logiczne połączenia. Powtórz z pooling=true i false. Porównaj SPID i ClientConnectionId; ponowne użycie nie jest gwarantowane, a SPID sam w sobie może zostać ponownie przydzielony. Czasy otwarcia to obserwacje, nie benchmark. SqlClient rozdziela pule m.in. według connection stringa i tożsamości Windows. W trybie delegate różni użytkownicy mogą mieć oddzielne pule.

## 8. Smoke test i wnioski

```powershell
./Invoke-SmokeTest.ps1 -ExpectedLogin AppSqlLogin10 -ExpectedAuth SQL
./Invoke-SmokeTest.ps1 -BaseUri https://aplikacja.firma.pl -Mode service -ExpectedLogin 'FIRMA\aplikacja' -ExpectedAuth KERBEROS -UseDefaultCredentials
./Invoke-SmokeTest.ps1 -BaseUri https://aplikacja.firma.pl -Mode delegate -ExpectedLogin 'FIRMA\marcin' -ExpectedAuth KERBEROS -UseDefaultCredentials
```

Skrypt sprawdza trzy próbki z poolingiem i bez, login, auth_scheme, liczbę wierszy, brak prawa INSERT i zgodność BusinessUser. Raport DMV setup/02-Inspect.sql wymaga praw diagnostycznych. Zapisz faktyczny wynik, również błędy. Zatrzymaj aplikację, usuń sekret ze środowiska i usuń wyłącznie własne obiekty labu po weryfikacji. Nie ma automatycznego DROP.

Kompilacja i testy rzeczywiste pozostają do wykonania. Nie przedstawiamy oczekiwanych wyników jako pomiarów.

**Uwierzytelnienie odpowiada na pytanie „kim jesteś?”. Autoryzacja odpowiada na pytanie „co wolno Ci zrobić?”. Diagnostyka pokazuje, co rzeczywiście się wydarzyło.**
