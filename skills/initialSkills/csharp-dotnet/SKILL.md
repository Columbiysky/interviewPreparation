---
name: csharp-dotnet
description: C#/.NET development: build, test, debug, interop, Windows native APIs. Use when working on .cs, .csproj, .sln files or P/Invoke code.
---

# C# / .NET

## Workflow
1. Inspect: `dotnet --info`, find `*.sln`/`*.csproj`, check `TargetFramework` and `Nullable`.
2. Build: `dotnet build -c Release --nologo` and read the first error, not the last.
3. Test: `dotnet test --no-build --logger "console;verbosity=normal"`; filter with `--filter "FullyQualifiedName~Name"`.
4. Format/analyze: `dotnet format --verify-no-changes`.

## Rules
- Always return complete, compilable code; list every `using`.
- Prefer `async/await`, `CancellationToken`, `IAsyncDisposable`, `Span<T>` in hot paths.
- Never block on async (`.Result`, `.Wait()`).
- Dispose `IDisposable`; use `using` declarations.

## Interop (P/Invoke, structs)
- Use `[StructLayout(LayoutKind.Sequential, Pack=...)]` and verify with `Marshal.SizeOf<T>()` against the C header.
- Prefer `LibraryImport` (source-generated) over `DllImport` on .NET 7+.
- Use `SafeHandle` for handles; set `SetLastError=true` and check `Marshal.GetLastWin32Error()`.
- Strings: specify `CharSet.Unicode`; be explicit about `bool` marshalling (`[MarshalAs(UnmanagedType.Bool)]`).
- Named pipes: `NamedPipeServerStream` with `PipeSecurity`, `PipeOptions.Asynchronous`.

## Debugging
- Crash: `dotnet-dump collect -p <pid>`, `dotnet-dump analyze` -> `clrstack`, `pe`.
- Perf/trace: `dotnet-trace`, `dotnet-counters`.
- Report the exact compiler error code (CSxxxx) and fix that line.
