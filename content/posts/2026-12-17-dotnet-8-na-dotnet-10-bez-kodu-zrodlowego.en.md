---
title: "How to Run a .NET 8 Application on .NET 10 Without Source Code – Major Version Roll Forward in Practice"
date: 2026-12-17T08:00:00+01:00
draft: false
translationKey: "dotnet-8-na-dotnet-10-bez-kodu-zrodlowego"
slug: "dotnet-8-na-dotnet-10-bez-kodu-zrodlowego"
description: "A practical case study of running a .NET 8 application on the .NET 10 runtime without recompilation or source code."
categories: [".NET", "Troubleshooting"]
tags: [".NET 8", ".NET 10", "PowerShell", "Roll Forward", "IBM MQ", "Application Modernization"]
---

Not every application modernization problem requires source code, recompilation, or replacement of libraries. Sometimes understanding the technology we already use is enough.

Today I encountered a case that initially looked like a migration from .NET Framework to .NET 10. In the end, a single configuration setting was sufficient for the startup test.

## 1. The problem

I received a compiled console application communicating with IBM MQ. Neither source code nor an SDK was available. The Windows x64 environment contained only the .NET 10 runtime. I considered decompilation and project reconstruction, but first decided to verify the assumption that this was a .NET Framework application.

The application name and paths have been anonymized. Additional diagnostic examples are instructions, not a record of every test actually performed.

## 2. Diagnostics first

**Do not solve a problem until you have established that it really exists in the form in which it was reported.**

```powershell
Get-ChildItem -Recurse -File |
    Where-Object { $_.Extension -in '.exe', '.dll', '.config' } |
    Select-Object Name, Length,
        @{Name='FileVersion';Expression={$_.VersionInfo.FileVersion}},
        @{Name='ProductVersion';Expression={$_.VersionInfo.ProductVersion}} |
    Format-Table -AutoSize
```

Among the dependencies I found:

| Component | Version |
|---|---|
| EXE / DLL | 1.0.0.0 |
| Microsoft.Extensions.Configuration | 9.0.3 |
| Microsoft.Extensions.DependencyInjection | 9.0.3 |
| Microsoft.Extensions.Logging | 9.0.3 |
| System.Text.Json | 9.0.3 |
| NLog | 5.4.0 |
| IBM MQ (amqmdnetstd.dll) | 9.4.2.0 |

An EXE and DLL sharing the same name suggested modern .NET. However, the Microsoft.Extensions library versions do not establish the application's target framework.

## 3. Runtime environment

```powershell
dotnet --info
dotnet --list-runtimes
Get-Content .\Application.runtimeconfig.json
```

The machine showed Microsoft.NETCore.App 10.0.16 x64, no SDK, and neither runtime 8 nor 9. An SDK is not required to run a framework-dependent application.

## 4. The runtimeconfig.json file

The relevant configuration was:

```json
{
  "runtimeOptions": {
    "tfm": "net8.0",
    "framework": {
      "name": "Microsoft.NETCore.App",
      "version": "8.0.0"
    }
  }
}
```

The application targeted .NET 8, not .NET Framework or .NET 9. This changed the entire approach.

## 5. Why is .NET 10 not sufficient by default?

Modern .NET supports side-by-side installation of runtimes. The host, including hostfxr, selects a framework according to its compatibility policy. The default policy does not allow an application to jump from .NET 8 to .NET 10. A major runtime change may affect APIs, security, serialization, networking, performance, and third-party libraries.

## 6. What is Roll Forward?

| Policy | Meaning |
|---|---|
| Disable | Requires the exact requested version |
| LatestPatch | Latest patch in the requested major.minor |
| Minor | Nearest higher minor in the same major if the requested minor is unavailable |
| LatestMinor | Highest available minor in the requested major |
| Major | Nearest higher major if the requested major cannot be used |
| LatestMajor | Highest available compatible major and minor |

The default is Minor. In this case, Major was the relevant policy.

## 7. Major versus LatestMajor

For an application requesting .NET 8 (patch versions omitted):

| Runtime | Minor | Major | LatestMajor |
|---|---|---|---|
| 8.0, 9.0, 10.0 | 8.0 | 8.0 | 10.0 |
| 9.0, 10.0 | — | 9.0 | 10.0 |
| 10.0 | — | 10.0 | 10.0 |
| 8.0, 10.0 | 8.0 | 8.0 | 10.0 |

Major does not always select the newest runtime. LatestMajor is more aggressive. In production I prefer to control that behavior explicitly.

## 8. Testing without modifying application files

In a controlled test environment, using the appropriate arguments and a test queue:

```powershell
dotnet --roll-forward Major .\Application.dll
```

```text
StartApp
info: Program[0]
      start app
```

The mechanism worked. The startup message confirmed execution of application code, but did not prove full MQ communication.

```text
Application.dll (net8.0)
         |
      .NET Host / hostfxr
         |
      rollForward = Major
         |
         +-- .NET 8  : NOT FOUND
         +-- .NET 9  : NOT FOUND
         +-- .NET 10 : AVAILABLE
                       |
                    CoreCLR
                       |
                 Application Start
```

I did not need decompilation, an SDK, recompilation, or installation of an older runtime.

## 9. Persistent configuration

After a successful test, back up runtimeconfig.json and add the setting:

```json
{
  "runtimeOptions": {
    "tfm": "net8.0",
    "rollForward": "Major",
    "framework": {
      "name": "Microsoft.NETCore.App",
      "version": "8.0.0"
    }
  }
}
```

Leave tfm, framework.version, and all other existing settings unchanged. The application remains compiled for .NET 8.

## 10. Automation with PowerShell 7

```powershell
$ErrorActionPreference = 'Stop'
$ConfigPath = (Resolve-Path '.\Application.runtimeconfig.json').Path
$BackupPath = '{0}.{1}.bak' -f $ConfigPath,
    (Get-Date -Format 'yyyyMMdd-HHmmssfff')

$Config = Get-Content -LiteralPath $ConfigPath -Raw |
    ConvertFrom-Json -AsHashtable
if ($Config.runtimeOptions.tfm -ne 'net8.0') {
    throw 'Unexpected Target Framework.'
}

Copy-Item -LiteralPath $ConfigPath -Destination $BackupPath
$OriginalHash = (Get-FileHash -LiteralPath $BackupPath -Algorithm SHA256).Hash

try {
    $Config.runtimeOptions['rollForward'] = 'Major'
    $Config | ConvertTo-Json -Depth 100 |
        Set-Content -LiteralPath $ConfigPath -Encoding utf8NoBOM
    $Verification = Get-Content -LiteralPath $ConfigPath -Raw |
        ConvertFrom-Json
    if ($Verification.runtimeOptions.rollForward -ne 'Major') {
        throw 'Configuration verification failed.'
    }
}
catch {
    Copy-Item -LiteralPath $BackupPath -Destination $ConfigPath -Force
    throw
}

[PSCustomObject]@{
    TargetFramework = $Verification.runtimeOptions.tfm
    RequestedRuntime = $Verification.runtimeOptions.framework.version
    RollForward = $Verification.runtimeOptions.rollForward
    Backup = $BackupPath
    OriginalSHA256 = $OriginalHash
    ModifiedSHA256 = (Get-FileHash -LiteralPath $ConfigPath -Algorithm SHA256).Hash
    Status = 'CONFIGURATION UPDATED'
}
```

The script creates a backup, calculates SHA-256, changes the policy and verifies the saved configuration. CONFIGURATION UPDATED does not establish application compatibility.

## 11. Environment variable

Alternatively, DOTNET_ROLL_FORWARD can be set for the current process and its children. I would not set it globally on a server.

```powershell
$PreviousValue = $env:DOTNET_ROLL_FORWARD
try {
    $env:DOTNET_ROLL_FORWARD = 'Major'
    & '.\Application.exe'
    Write-Host "Exit code: $LASTEXITCODE"
}
finally {
    if ($null -eq $PreviousValue) {
        Remove-Item Env:\DOTNET_ROLL_FORWARD -ErrorAction SilentlyContinue
    } else {
        $env:DOTNET_ROLL_FORWARD = $PreviousValue
    }
}
```

Precedence from lowest to highest: runtimeconfig.json, DOTNET_ROLL_FORWARD, and the dotnet host's --roll-forward argument.

## 12. Proving which runtime was loaded

Dotnet --info does not prove which runtime a particular process loaded. Inspect coreclr.dll using the verified PID and appropriate permissions:

```powershell
# Replace 12340 with the verified application PID.
$Process = Get-Process -Id 12340
$Process.Modules |
    Where-Object ModuleName -eq 'coreclr.dll' |
    Select-Object FileName,
        @{Name='RuntimeVersion';Expression={$_.FileVersionInfo.ProductVersion}}
```

```text
C:\Program Files\dotnet\shared\Microsoft.NETCore.App\10.0.16\coreclr.dll
```

The path and PID are illustrative rather than measured results from this case.

## 13. Host diagnostics

The .NET 10 host supports DOTNET_HOST_TRACE. Older hosts used COREHOST_TRACE and its related variables. Tracing is particularly useful for short-lived processes. Running an application may perform business operations, so test only in a controlled environment.

```powershell
$Names = 'DOTNET_HOST_TRACE','DOTNET_HOST_TRACE_VERBOSITY','DOTNET_HOST_TRACEFILE'
$Previous = @{}
foreach ($Name in $Names) {
    $Previous[$Name] = [Environment]::GetEnvironmentVariable($Name,'Process')
}
try {
    $env:DOTNET_HOST_TRACE = '1'
    $env:DOTNET_HOST_TRACE_VERBOSITY = '4'
    $env:DOTNET_HOST_TRACEFILE = Join-Path $env:TEMP 'Application-host-trace.log'
    dotnet --roll-forward Major .\Application.dll
}
finally {
    foreach ($Name in $Names) {
        [Environment]::SetEnvironmentVariable($Name,$Previous[$Name],'Process')
    }
}
```

Protect the resulting log because it may contain environment details and paths.

## 14. Third-party dependencies

The application contained IBM MQ client library version 9.4.2.0. I did not establish official support for this version on .NET 10. IBM documentation describes .NET 10 support starting with MQ 9.4.5; verify the current support matrix for the exact client before deployment.

I distinguish runtime compatibility, functional compatibility, and vendor support. Startup success does not prove the other two. Do not replace individual DLLs without evaluating dependencies and binary compatibility.

## 15. Production checklist

- [ ] Confirm the target framework and inventory dependencies.
- [ ] Back up configuration and verify the loaded runtime.
- [ ] Test startup, Queue Manager connectivity, authentication and TLS.
- [ ] Test sending and receiving messages where applicable.
- [ ] Test transactions, error handling and reconnection after network failure.
- [ ] Review logs, performance and regression tests.
- [ ] Confirm vendor support and test rollback.

For SQL Server applications I would also check Microsoft.Data.SqlClient, System.Data.SqlClient, encryption, Windows Authentication, Kerberos, pooling, transactions, timeouts and retry behavior.

## 16. Rollback

```powershell
Copy-Item -LiteralPath $BackupPath -Destination $ConfigPath -Force -ErrorAction Stop
if ((Get-FileHash -LiteralPath $BackupPath).Hash -ne
    (Get-FileHash -LiteralPath $ConfigPath).Hash) {
    throw 'Rollback verification failed.'
}
Write-Host 'Configuration rollback: PASS'
```

Restoring configuration does not restore a working runtime. If .NET 8 is unavailable, the application may fail to start again. A complete rollback plan must include a compatible runtime.

## 17. Is this migration?

No. Roll Forward does not change the target framework, IL, NuGet packages, or source code. It does not expose new APIs to already compiled code or guarantee compatibility. A full migration involves rebuilding the project and testing it. Roll Forward is an operational mechanism.

## 18. Limitations

This does not migrate classic .NET Framework applications, Native AOT applications, or self-contained applications with their own runtime. It cannot fix removed APIs, missing libraries, x86/x64 differences, or incompatible serialization. WPF, Windows Forms and ASP.NET Core may require additional shared frameworks.

## 19. Case study results

| Item | Result |
|---|---|
| Target framework | net8.0 |
| Available runtime | .NET 10.0.16 x64 |
| Source code / SDK | Unavailable |
| Decompilation / recompilation | Not required |
| Mechanism | Major Roll Forward |
| Startup test | PASS |
| Full regression and vendor support | Not established |

## 20. An administrator's reflection

Over years of working with SQL Server, operating systems and applications, I have learned that complexity is not a measure of solution quality. I did not need to become the developer of an application whose source code I did not have. Understanding the .NET host was enough.

**Diagnose first. Understand the mechanism next. Only then make a change.** Choose the smallest change that effectively addresses the actual problem.

## Documentation

- [Microsoft Learn – Select which .NET version to use](https://learn.microsoft.com/en-us/dotnet/core/versions/selection)
- [Microsoft Learn – dotnet command](https://learn.microsoft.com/en-us/dotnet/core/tools/dotnet)
- [Microsoft Learn – .NET environment variables](https://learn.microsoft.com/en-us/dotnet/core/tools/dotnet-environment-variables)
- [Microsoft Learn – Troubleshoot app launch failures](https://learn.microsoft.com/en-us/dotnet/core/runtime-discovery/troubleshoot-app-launch)
- [GitHub – Framework Version Resolution](https://github.com/dotnet/runtime/blob/main/docs/design/features/framework-version-resolution.md)
- [IBM MQ documentation](https://www.ibm.com/docs/en/ibm-mq/9.4.x)

---

Marcin Pytlik | SQLManiak
