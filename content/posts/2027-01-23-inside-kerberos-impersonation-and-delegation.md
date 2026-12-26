---
title: "Inside Kerberos #8 — Impersonacja, Protocol Transition i delegacja"
date: 2027-01-23T08:00:00+01:00
draft: false
translationKey: "inside-kerberos-impersonation-and-delegation"
description: "Inside Kerberos #8 — Impersonacja, Protocol Transition i delegacja"
categories: ["Inside Kerberos", "SQL Server"]
tags: ["Kerberos", "KCD", "RBCD", "Active Directory", "SQL Server 2022"]
---

## 1. Trzy granice bezpieczeństwa

Kontynuujemy przykład: FIRMA\marcin korzysta z https://aplikacja.firma.pl, aplikacja A działa jako FIRMA\aplikacja, a SQLB.firma.pl:1313 jako FIRMA\gMSA_SQL02$. Uwierzytelnienie żądania, wykonanie kodu w kontekście użytkownika i uzyskanie dostępu do zdalnej usługi są różnymi operacjami. W ASP.NET Core na Windows sama obecność ClaimsPrincipal nie oznacza dostępności tokenu Windows. Proces ma token podstawowy, a wątek może mieć token impersonacji.

| Poziom tokenu Windows | Znaczenie |
|---|---|
| Anonymous | Brak możliwości identyfikacji klienta przez serwer |
| Identification | Można ustalić tożsamość i informacje bezpieczeństwa |
| Impersonation | Można działać jako klient lokalnie |
| Delegation | Możliwość reprezentowania klienta także zdalnie, zależnie od poświadczeń i polityki |

Poziom tokenu jest wskazówką diagnostyczną, nie gwarancją udanego połączenia SQL. Ostateczny dowód to tożsamość i protokół rzeczywistej sesji.

![Impersonacja i delegacja](/images/inside-kerberos/08-token-boundary.svg)

## 2. Impersonacja w aplikacji

ASP.NET Core domyślnie wykonuje kod w kontekście procesu. Przy Windows Authentication można uzyskać WindowsIdentity żądania i jawnie otworzyć połączenie w jego kontekście. Fragment wymaga Windows, uwierzytelnionego żądania, Microsoft.Data.SqlClient i odpowiedniej konfiguracji hosta. Nie buduje tokenu z tekstowej nazwy użytkownika.

```csharp
if (HttpContext.User.Identity is not WindowsIdentity identity ||
    !identity.IsAuthenticated)
    throw new InvalidOperationException("Windows identity required.");

await WindowsIdentity.RunImpersonatedAsync(identity.AccessToken, async () =>
{
    using var current = WindowsIdentity.GetCurrent();
    // Log identity and impersonation level only, never token data.
    logger.LogInformation("Identity={Identity}; Level={Level}",
        current.Name, current.ImpersonationLevel);
    await using var connection = new SqlConnection(cs);
    await connection.OpenAsync();
    // Execute and dispose within the impersonated context.
});
```

cs używa Integrated Security=True, Encrypt=True i TrustServerCertificate=False. Connection Pooling uwzględnia tożsamość Windows; do kontrolowanego testu można użyć Pooling=False. Nie wykonuj operacji poza zakresem impersonacji. Claims z formularza lub OIDC nie są automatycznie tokenem Windows.

## 3. Klasyczne KCD: pierwszy Hop korzysta z Kerberosa

Stacja użytkownika uzyskuje bilet do HTTP/aplikacja.firma.pl i przedstawia go A. Usługa A nie potrzebuje hasła ani TGT użytkownika. Przy S4U2Proxy (Service for User to Proxy) przedstawia KDC własne poświadczenia TGS oraz bilet dowodowy (evidence ticket) użytkownika do A, wskazując docelowy SPN SQL. KDC sprawdza m.in. flagę forwardable, listę dozwolonych usług i ograniczenia konta użytkownika. Jeśli warunki są spełnione, wydaje bilet do B w imieniu użytkownika i klucz sesyjny dla A. B weryfikuje bilet swoim kluczem usługi, a SQL autoryzuje użytkownika.

Klasyczna konfiguracja „Use Kerberos only” odpowiada liście msDS-AllowedToDelegateTo na rzeczywistym koncie usługi A, bez włączania TrustedToAuthForDelegation. W IIS rzeczywisty właściciel SPN HTTP zależy od konfiguracji kernel-mode i useAppPoolCredentials.

## 4. Protocol Transition: pierwszy Hop nie jest Kerberosem

Jeśli aplikacja uwierzytelniła użytkownika innym mechanizmem (np. certyfikatem), może — przy odpowiednim zaufaniu i implementacji — uzyskać bilet Kerberos w jego imieniu. Najpierw musi wiarygodnie powiązać uwierzytelnioną tożsamość z kontem AD. Nie wolno przyjmować nazwy użytkownika z dowolnego parametru HTTP.

S4U2Self (Service for User to Self): A żąda biletu do własnej usługi w imieniu użytkownika, używając własnego TGT. Bilet zawiera tożsamość użytkownika, ale nie jest jego TGT ani dowodem, że użytkownik sam wykonał logowanie Kerberos do A. Sam S4U2Self nie daje dostępu do SQL.

S4U2Proxy: A używa otrzymanego biletu jako evidence ticket i żąda biletu do B. Klasyczny Protocol Transition wymaga odpowiedniej flagi TrustedToAuthForDelegation („Use any authentication protocol”) oraz listy docelowych SPN. S4U2Self może istnieć bez tej flagi, lecz możliwość uzyskania biletu forwardable i dalszej delegacji zależy od polityki. Ograniczenia użytkownika nadal obowiązują.

![S4U2Self i S4U2Proxy](/images/inside-kerberos/08-s4u-flow.svg)

Nie jest to przepis na automatyczną konwersję dowolnego logowania OIDC na Kerberos. Host musi obsługiwać odpowiedni mechanizm uzyskania kontekstu Windows. Usługa z Protocol Transition jest szczególnie wrażliwą granicą zaufania: KDC polega na niej przy ustaleniu tożsamości użytkownika.

## 5. RBCD: zaufanie definiowane po stronie zasobu

Resource-Based Constrained Delegation (RBCD) przenosi politykę na konto usługi docelowej B. Atrybut msDS-AllowedToActOnBehalfOfOtherIdentity jest deskryptorem zabezpieczeń; właściwość PowerShell PrincipalsAllowedToDelegateToAccount pomaga go odczytać. A nie musi mieć klasycznej listy dozwolonych SPN dla tej ścieżki. W RBCD S4U2Proxy może w określonych warunkach zaakceptować niewysyłalny dalej (non-forwardable) bilet S4U2Self dla użytkownika bez ograniczeń delegacji; nie jest to obejście ochrony konta.

![Klasyczne KCD i RBCD](/images/inside-kerberos/08-delegation-trust.svg)

| Model | Gdzie jest polityka | Zakres |
|---|---|---|
| Klasyczne KCD | Konto A | Lista SPN usług docelowych |
| Klasyczne KCD + Protocol Transition | Konto A | Lista SPN oraz uprawnienie przejścia protokołu |
| RBCD | Konto B | Zaufane tożsamości usług źródłowych |

RBCD ogranicza zaufanie do konta zasobu, a nie do pojedynczego SPN na tym koncie; dlatego dedykowana tożsamość usługi i kontrola praw zapisu do obiektu AD są istotne. Nie traktuj RBCD jako automatycznego zamiennika KCD dla każdego produktu.

**Granica wsparcia SQL Server:** dokumentacja Linked Servers wskazuje obsługę pass-through z klasyczną ograniczoną delegacją od SQL Server 2017 CU17, ale nie obsługuje RBCD w tym scenariuszu. Aplikacja webowa → SQL to odrębna ścieżka; sprawdź wsparcie hosta, sterownika i konkretnej konfiguracji. Nie używaj Linked Servera jako testu poprawności RBCD.

## 6. Diagnostyka bez zmiany AD

Poniższe polecenia są tylko do odczytu. Wymagają modułu ActiveDirectory i odpowiednich praw. Zakładamy zwykłe konto aplikacji i gMSA SQL. W przypadku innego typu konta użyj odpowiedniego polecenia Get-ADUser, Get-ADServiceAccount lub Get-ADComputer.

```powershell
setspn -Q HTTP/aplikacja.firma.pl
setspn -Q MSSQLSvc/SQLB.firma.pl:1313
Get-ADUser aplikacja -Properties ServicePrincipalName,msDS-AllowedToDelegateTo,TrustedForDelegation,TrustedToAuthForDelegation |
    Select-Object Name,ServicePrincipalName,msDS-AllowedToDelegateTo,TrustedForDelegation,TrustedToAuthForDelegation
Get-ADServiceAccount gMSA_SQL02 -Properties PrincipalsAllowedToDelegateToAccount |
    Select-Object Name,PrincipalsAllowedToDelegateToAccount
Get-ADUser marcin -Properties AccountNotDelegated |
    Select-Object Name,AccountNotDelegated
Get-ADAccountAuthorizationGroup -Identity marcin |
    Select-Object Name,SID
```

Sprawdź członkostwo w Protected Users (SID grupy kończy się RID 525 w domenie) i flagę AccountNotDelegated. Nie osłabiaj tych zabezpieczeń w celu naprawienia aplikacji. Na kliencie klist pokazuje bilety jego sesji, nie automatycznie sesji usługi A. Na DC zdarzenia 4769 mogą pomóc przy odpowiednim audycie; koreluj czas, konto i usługę. Brak nowego zdarzenia nie przesądza o braku biletu z cache.

## 7. Macierz laboratoryjna i oczekiwane wyniki

W izolowanej domenie użyj oddzielnych kont, zaufanego TLS oraz minimalnych uprawnień SQL. Najpierw zweryfikuj połączenie aplikacji we własnym kontekście, następnie z impersonacją i klasycznym KCD. Protocol Transition i RBCD traktuj jako odrębne testy hosta, który je obsługuje. Nie zmieniaj polityki produkcyjnej ani nie włączaj nieograniczonej delegacji.

```sql
SELECT ORIGINAL_LOGIN() AS OriginalLogin,
       SUSER_SNAME() AS SecurityContext,
       CONNECTIONPROPERTY('auth_scheme') AS AuthScheme,
       CONNECTIONPROPERTY('net_transport') AS Transport,
       CONNECTIONPROPERTY('local_tcp_port') AS LocalPort;
```

| Test | Oczekiwany wynik |
|---|---|
| Konto aplikacji, bez impersonacji | FIRMA\aplikacja, KERBEROS przy poprawnym SPN |
| Impersonacja bez skutecznej delegacji | Dostęp zdalny może zostać odrzucony |
| Klasyczne KCD, poprawny pierwszy Hop | FIRMA\marcin, KERBEROS |
| Protocol Transition, wspierany host | FIRMA\marcin, KERBEROS |
| RBCD, wspierany host i poprawna polityka | FIRMA\marcin, KERBEROS |
| Użytkownik chroniony przed delegacją | Brak oczekiwanej delegacji |

Rejestruj wynik faktyczny, nie oczekiwany jako pomiar. Nie zakładaj, że każdy błąd to ANONYMOUS LOGON. SQL login, CONNECT SQL i prawa do obiektów nadal obowiązują. Nie uruchomiono tych testów w rzeczywistym AD/SQL w ramach przygotowania artykułu.

## 8. Wnioski

Impersonacja określa, w czyim kontekście wykonywany jest kod. Delegacja określa, czy usługa może uwierzytelnić się zdalnie w imieniu użytkownika. Protocol Transition pozwala wspieranej usłudze przejść od innego sposobu uwierzytelnienia do Kerberosa, ale nie zwalnia jej z odpowiedzialności za tożsamość.

**S4U2Self daje bilet do siebie. S4U2Proxy daje bilet do innej usługi. Żaden nie nadaje uprawnień SELECT.**

Dalej: NTLM, Microsoft Entra ID i tokeny dostępowe w odcinku 9.

## Źródła

- [MS-SFU: S4U2Self](https://learn.microsoft.com/en-us/openspecs/windows_protocols/ms-sfu/02636893-7a1f-4357-af9a-b672e3e3de13)
- [MS-SFU: S4U2Proxy](https://learn.microsoft.com/en-us/openspecs/windows_protocols/ms-sfu/bde93b0e-f3c9-4ddf-9f44-e1453be7af5a)
- [MS-SFU: S4U2Proxy request and RBCD](https://learn.microsoft.com/en-us/openspecs/windows_protocols/ms-sfu/ddb2cafd-1f01-4834-b52a-d4a5b34cd960)
- [ASP.NET Core Windows Authentication](https://learn.microsoft.com/en-us/aspnet/core/security/authentication/windowsauth?view=aspnetcore-10.0)
- [SQL Server Linked Servers](https://learn.microsoft.com/en-us/sql/relational-databases/linked-servers/linked-servers-database-engine?view=sql-server-ver16)

[Materiały laboratoryjne](https://github.com/marcinpytlik/SQLManiak/tree/master/labs/InsideKerberos).
