function Test-WinUtilWSLFeatureEnabled {
    <#
    .SYNOPSIS
        Returns $true only if the WSL runtime is actually installed and usable, based on
        "wsl --status" exiting with code 0.

    .DESCRIPTION
        "wsl --status" is the single source of truth: it exits 0 when WSL is installed and
        non-zero otherwise (confirmed live: exit code 50 with "The Windows Subsystem for Linux
        is not installed" after "wsl --uninstall"). Any non-zero exit is treated as "not
        usable," not just 50 specifically, since the exact set of failure codes wsl.exe can
        return isn't fully known.

        This deliberately does NOT query the Microsoft-Windows-Subsystem-Linux /
        VirtualMachinePlatform optional features via Get-WindowsOptionalFeature anymore. That
        DISM-backed call was unreliable as a detection step: an unfiltered query routinely takes
        several seconds when elevated, which regularly blew the timeout below and reported WSL
        as missing on machines where it was installed and working. It's also the wrong signal -
        "wsl --uninstall" leaves both features enabled, and the Store-delivered WSL doesn't
        depend on the inbox Microsoft-Windows-Subsystem-Linux feature at all.

        Bounded to a few seconds via Invoke-WinUtilWithTimeout - wsl.exe can hang trying to
        reach the Microsoft Store when WSL isn't installed. Resolve-WinUtilPrerequisites calls
        this synchronously on the UI thread (it has to, to show its modal dialog), so a hung
        call here would freeze the whole app.

        Checks $sync.WSLRuntimeUninstalled first (set by Uninstall-WinUtilFeatureWSL, cleared by
        Install-WinUtilFeatureWSL) - a fast short-circuit for the one case we can be certain
        about (we just uninstalled it ourselves, this session) without calling wsl.exe at all.
    #>
    if ($null -ne $sync -and $sync.ContainsKey("WSLRuntimeUninstalled") -and $sync.WSLRuntimeUninstalled) {
        return $false
    }

    Invoke-WinUtilWithTimeout -TimeoutSeconds 8 -DefaultValue $false -ScriptBlock {
        try {
            & wsl --status 2>&1 | Out-Null
            return ($LASTEXITCODE -eq 0)
        } catch {
            return $false
        }
    }
}
