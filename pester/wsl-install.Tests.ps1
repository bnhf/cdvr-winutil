#===========================================================================
# Tests - WSL2 / WSL distro / WSL command install
#===========================================================================

BeforeAll {
    $script:repoRoot = (Resolve-Path (Join-Path $PSScriptRoot "..")).Path
    . (Join-Path $script:repoRoot "functions\private\Invoke-WinUtilWithTimeout.ps1")
    . (Join-Path $script:repoRoot "functions\private\Install-WinUtilFeatureWSL.ps1")
    . (Join-Path $script:repoRoot "functions\private\Install-WinUtilWSLDistro.ps1")
    . (Join-Path $script:repoRoot "functions\private\Install-WinUtilWSLCommand.ps1")
    . (Join-Path $script:repoRoot "functions\private\Test-WinUtilDockerAvailableInWSL.ps1")

    function wsl {
        param([Parameter(ValueFromRemainingArguments = $true)]$Arguments)
    }
    function Write-WinUtilLog {
        param($Message, $Level, $Component)
    }
    function Test-WinUtilWSLFeatureEnabled { $true }
    function Test-WinUtilWSLDistroInstalled { param($Distro) $true }
    function Test-WinUtilWSLCommandInstalled { param($Distro, $InstallCheckCommand) $false }
    function Set-WinUtilNoBomFileContent { param($Path, $Value) }
    function Set-WinUtilTweaksProgressIndicator { param($Visible, $Label, $Percent) }
    function Get-WinUtilLanIPAddress { "192.168.1.50" }
    function Invoke-WPFUIThread { param([scriptblock]$ScriptBlock) }
    function Show-WinUtilMessage { param($Message, $Title, $Button, $Icon) }
}

Describe "Install-WinUtilFeatureWSL" {
    BeforeEach {
        $script:sync = [Hashtable]::Synchronized(@{ WSLRuntimeUninstalled = $true })
        Mock Write-WinUtilLog { }
        Mock wsl { $global:LASTEXITCODE = 0 }
        Mock Invoke-WinUtilWithTimeout { & $ScriptBlock @ArgumentList }
    }

    AfterEach {
        Remove-Variable -Name sync -Scope Script -ErrorAction SilentlyContinue
    }

    It "enables WSL2, clears the uninstalled-this-session flag, and reports success when confirmed usable" {
        Mock Test-WinUtilWSLFeatureEnabled { $true }

        Install-WinUtilFeatureWSL -Packages @([pscustomobject]@{ content = "WSL2" })

        $script:sync.WSLRuntimeUninstalled | Should -BeFalse
        Should -Invoke -CommandName Write-WinUtilLog -Times 0 -Exactly -ParameterFilter { $Level -eq "ERROR" }
        Should -Invoke -CommandName Write-WinUtilLog -Times 1 -Exactly -ParameterFilter { $Message -eq "WSL2: WSL2 is enabled and usable." }
    }

    It "warns instead of failing outright when wsl --install times out, then still checks real status" {
        # Regression guard for a real production hang: "wsl --install" (like "wsl --install -d
        # <distro>", see Install-WinUtilWSLDistro.ps1) can hang well beyond a normal install -
        # a timeout here must not be treated as a hard failure, since the underlying work may
        # have already succeeded.
        Mock Invoke-WinUtilWithTimeout { $null }
        Mock Test-WinUtilWSLFeatureEnabled { $true }

        Install-WinUtilFeatureWSL -Packages @([pscustomobject]@{ content = "WSL2" })

        Should -Invoke -CommandName Write-WinUtilLog -Times 1 -Exactly -ParameterFilter {
            $Level -eq "WARN" -and $Message -like "wsl --install --no-distribution did not finish*"
        }
        Should -Invoke -CommandName Write-WinUtilLog -Times 1 -Exactly -ParameterFilter { $Message -eq "WSL2: WSL2 is enabled and usable." }
    }

    It "warns that a restart is likely needed when WSL2 doesn't yet appear usable" {
        Mock Test-WinUtilWSLFeatureEnabled { $false }

        Install-WinUtilFeatureWSL -Packages @([pscustomobject]@{ content = "WSL2" })

        Should -Invoke -CommandName Write-WinUtilLog -Times 1 -Exactly -ParameterFilter {
            $Level -eq "WARN" -and $Message -like "*restart is likely required*"
        }
    }
}

Describe "Install-WinUtilWSLDistro" {
    BeforeEach {
        Mock Write-WinUtilLog { }
        Mock wsl { $global:LASTEXITCODE = 0 }
        Mock Invoke-WinUtilWithTimeout { & $ScriptBlock @ArgumentList }
    }

    It "installs a distro and reports success when it's confirmed registered afterward" {
        Mock Test-WinUtilWSLDistroInstalled { $true }

        $package = [pscustomobject]@{ content = "Debian (WSL)"; distro = "Debian" }
        Install-WinUtilWSLDistro -Packages @($package)

        Should -Invoke -CommandName Write-WinUtilLog -Times 0 -Exactly -ParameterFilter { $Level -eq "ERROR" }
        Should -Invoke -CommandName Write-WinUtilLog -Times 1 -Exactly -ParameterFilter { $Message -like "Debian (WSL) (Debian) is installed and registered*" }
    }

    It "reports success on a timeout when the distro is confirmed registered anyway" {
        # Regression guard for the exact reported bug: "wsl --install -d Debian" never returned
        # control (it auto-launches the distro for first-run username/password setup, which
        # hangs with no console attached), but "wsl --list" showed Debian was already fully
        # registered. A timeout here must not be reported as a failure once independently
        # verified as actually successful.
        Mock Invoke-WinUtilWithTimeout { $null }
        Mock Test-WinUtilWSLDistroInstalled { $true }

        $package = [pscustomobject]@{ content = "Debian (WSL)"; distro = "Debian" }
        Install-WinUtilWSLDistro -Packages @($package)

        Should -Invoke -CommandName Write-WinUtilLog -Times 1 -Exactly -ParameterFilter {
            $Level -eq "WARN" -and $Message -like "wsl --install -d Debian did not finish*"
        }
        Should -Invoke -CommandName Write-WinUtilLog -Times 0 -Exactly -ParameterFilter { $Level -eq "ERROR" }
        Should -Invoke -CommandName Write-WinUtilLog -Times 1 -Exactly -ParameterFilter { $Message -like "*is installed and registered*" }
    }

    It "reports an error when the distro is not registered after the install attempt" {
        Mock Test-WinUtilWSLDistroInstalled { $false }

        $package = [pscustomobject]@{ content = "Debian (WSL)"; distro = "Debian" }
        Install-WinUtilWSLDistro -Packages @($package)

        Should -Invoke -CommandName Write-WinUtilLog -Times 1 -Exactly -ParameterFilter {
            $Level -eq "ERROR" -and $Message -like "*does not appear to be registered*"
        }
    }

    It "logs an error and skips a package missing a distro name" {
        $package = [pscustomobject]@{ content = "Bad Entry"; distro = "" }
        Install-WinUtilWSLDistro -Packages @($package)

        Should -Invoke -CommandName wsl -Times 0 -Exactly
        Should -Invoke -CommandName Write-WinUtilLog -Times 1 -Exactly -ParameterFilter { $Level -eq "ERROR" }
    }
}

Describe "Install-WinUtilWSLCommand" {
    BeforeEach {
        Mock Write-WinUtilLog { }
        Mock wsl { $global:LASTEXITCODE = 0 }
        Mock Invoke-WinUtilWithTimeout { & $ScriptBlock @ArgumentList }
        Mock Set-WinUtilNoBomFileContent { }
        Mock Remove-Item { }
        Mock Get-WinUtilLanIPAddress { "192.168.1.50" }
        Mock Test-WinUtilWSLCommandInstalled { $false }
        Mock Invoke-WPFUIThread { param([scriptblock]$ScriptBlock) & $ScriptBlock }
        Mock Show-WinUtilMessage { }
    }

    It "substitutes {{LAN_IP}} with the detected LAN address" {
        # This is what CHANNELS_DVR in Olivetin's command now uses instead of a hardcoded
        # "host.docker.internal" - see Get-WinUtilLanIPAddress.ps1 for why.
        $package = [pscustomobject]@{ Key = "olivetin"; content = "Olivetin"; distro = "Debian"; command = "docker run -e CHANNELS_DVR={{LAN_IP}}:8089 image" }
        Install-WinUtilWSLCommand -Action Install -Packages @($package)

        Should -Invoke -CommandName Set-WinUtilNoBomFileContent -Times 1 -Exactly -ParameterFilter {
            $Value -eq "docker run -e CHANNELS_DVR=192.168.1.50:8089 image"
        }
    }

    It "falls back to host.docker.internal for {{LAN_IP}} when it can't be determined" {
        Mock Get-WinUtilLanIPAddress { $null }

        $package = [pscustomobject]@{ Key = "olivetin"; content = "Olivetin"; distro = "Debian"; command = "docker run -e CHANNELS_DVR={{LAN_IP}}:8089 image" }
        Install-WinUtilWSLCommand -Action Install -Packages @($package)

        Should -Invoke -CommandName Set-WinUtilNoBomFileContent -Times 1 -Exactly -ParameterFilter {
            $Value -eq "docker run -e CHANNELS_DVR=host.docker.internal:8089 image"
        }
        Should -Invoke -CommandName Write-WinUtilLog -Times 1 -Exactly -ParameterFilter {
            $Level -eq "WARN" -and $Message -like "Could not determine a LAN IP address*"
        }
    }

    It "runs the command and logs completion on success" {
        $package = [pscustomobject]@{ Key = "olivetin"; content = "Olivetin"; distro = "Debian"; command = "echo hi" }
        Install-WinUtilWSLCommand -Action Install -Packages @($package)

        Should -Invoke -CommandName Write-WinUtilLog -Times 1 -Exactly -ParameterFilter { $Message -eq "Olivetin install completed." }
    }

    It "writes the script without a BOM, via Set-WinUtilNoBomFileContent rather than Set-Content" {
        # Regression guard for a real production bug: Set-Content -Encoding UTF8 prepends a
        # byte-order-mark under Windows PowerShell 5.1 (confirmed live), which bash doesn't
        # strip, corrupting the first word of the script - "docker: command not found" was
        # actually a mangled "<BOM>docker".
        $package = [pscustomobject]@{ Key = "olivetin"; content = "Olivetin"; distro = "Debian"; command = "docker run hello" }
        Install-WinUtilWSLCommand -Action Install -Packages @($package)

        Should -Invoke -CommandName Set-WinUtilNoBomFileContent -Times 1 -Exactly -ParameterFilter {
            $Value -eq "docker run hello"
        }
    }

    It "reports failure, not completion, when the command exits non-zero" {
        # Regression guard for a real production bug: a failed docker command (exit 127,
        # "command not found") was still logged as "install completed" - only the ABSENCE of
        # output was treated as a failure before, not a non-zero exit code.
        Mock wsl { $global:LASTEXITCODE = 127; "docker: command not found" }

        $package = [pscustomobject]@{ Key = "olivetin"; content = "Olivetin"; distro = "Debian"; command = "docker run hello" }
        Install-WinUtilWSLCommand -Action Install -Packages @($package)

        Should -Invoke -CommandName Write-WinUtilLog -Times 0 -Exactly -ParameterFilter { $Message -eq "Olivetin install completed." }
        Should -Invoke -CommandName Write-WinUtilLog -Times 1 -Exactly -ParameterFilter {
            $Level -eq "ERROR" -and $Message -like "Olivetin install FAILED (exit code: 127)*"
        }
    }

    It "warns instead of failing outright when the command times out" {
        # No independent way to verify an arbitrary command's success after a timeout (unlike
        # the distro/feature installers above), so this can only warn, not confirm either way.
        Mock Invoke-WinUtilWithTimeout { $null }

        $package = [pscustomobject]@{ Key = "olivetin"; content = "Olivetin"; distro = "Debian"; command = "echo hi" }
        Install-WinUtilWSLCommand -Action Install -Packages @($package)

        Should -Invoke -CommandName Write-WinUtilLog -Times 1 -Exactly -ParameterFilter {
            $Level -eq "WARN" -and $Message -like "Olivetin install did not finish*"
        }
        Should -Invoke -CommandName Write-WinUtilLog -Times 0 -Exactly -ParameterFilter { $Message -eq "Olivetin install completed." }
    }

    It "retries once when WSL times out connecting to the distro, and reports success if the retry works" {
        # Regression guard for a real report: Olivetin EZ-Start failed with
        # Wsl/Service/WSAETIMEDOUT (exit -1) even though the distro was running and wsl.exe had
        # just worked for the docker check - the script never started, so retrying is safe.
        Mock Start-Sleep { }
        $script:wslCalls = 0
        Mock wsl {
            $script:wslCalls++
            if ($script:wslCalls -eq 1) {
                $global:LASTEXITCODE = -1
                "A connection attempt failed...`nError code: Wsl/Service/WSAETIMEDOUT"
            } else {
                $global:LASTEXITCODE = 0
                "ok"
            }
        }

        $package = [pscustomobject]@{ Key = "olivetin"; content = "Olivetin"; distro = "Debian"; command = "echo hi" }
        Install-WinUtilWSLCommand -Action Install -Packages @($package)

        Should -Invoke -CommandName wsl -Times 2 -Exactly
        Should -Invoke -CommandName Write-WinUtilLog -Times 1 -Exactly -ParameterFilter {
            $Level -eq "WARN" -and $Message -like "*Wsl/Service/WSAETIMEDOUT*retrying once*"
        }
        Should -Invoke -CommandName Write-WinUtilLog -Times 1 -Exactly -ParameterFilter { $Message -eq "Olivetin install completed." }
    }

    It "retries only once, then reports failure, when WSL keeps timing out" {
        Mock Start-Sleep { }
        Mock wsl { $global:LASTEXITCODE = -1; "Error code: Wsl/Service/WSAETIMEDOUT" }

        $package = [pscustomobject]@{ Key = "olivetin"; content = "Olivetin"; distro = "Debian"; command = "echo hi" }
        Install-WinUtilWSLCommand -Action Install -Packages @($package)

        Should -Invoke -CommandName wsl -Times 2 -Exactly
        Should -Invoke -CommandName Write-WinUtilLog -Times 1 -Exactly -ParameterFilter {
            $Level -eq "ERROR" -and $Message -like "Olivetin install FAILED (exit code: -1)*"
        }
    }

    It "does not retry an ordinary command failure" {
        # Only the WSL service's own connection timeout is safe to retry - a real failure from
        # the script itself may have already done part of its work.
        Mock Start-Sleep { }
        Mock wsl { $global:LASTEXITCODE = 125; "docker: Error response from daemon: Conflict." }

        $package = [pscustomobject]@{ Key = "olivetin"; content = "Olivetin"; distro = "Debian"; command = "echo hi" }
        Install-WinUtilWSLCommand -Action Install -Packages @($package)

        Should -Invoke -CommandName wsl -Times 1 -Exactly
        Should -Invoke -CommandName Start-Sleep -Times 0 -Exactly
    }

    It "logs the plain stderr text, not PowerShell's ErrorRecord formatting, when the command writes to stderr" {
        # Regression guard for a real production case: installing Olivetin (which runs "docker
        # pull" inside the distro) logged a genuine success (exit 0, correct output) alongside
        # what looked like a crash - docker's own progress line on stderr came through as a full
        # "NativeCommandError" dump (message, "At line:X char:Y", CategoryInfo,
        # FullyQualifiedErrorId) instead of the plain text docker actually wrote, because 2>&1
        # wraps stderr lines as [ErrorRecord] objects that Out-String formats verbosely.
        Mock wsl {
            $global:LASTEXITCODE = 0
            Write-Error "latest: Pulling from bnhf/olivetin" -ErrorAction Continue
            "Status: Image is up to date for bnhf/olivetin:latest"
        }

        $package = [pscustomobject]@{ Key = "olivetin"; content = "Olivetin"; distro = "Debian"; command = "docker pull bnhf/olivetin" }
        Install-WinUtilWSLCommand -Action Install -Packages @($package)

        Should -Invoke -CommandName Write-WinUtilLog -Times 1 -Exactly -ParameterFilter {
            $Message -like "*latest: Pulling from bnhf/olivetin*" -and
                $Message -notlike "*CategoryInfo*" -and
                $Message -notlike "*NativeCommandError*"
        }
    }

    It "checks docker availability first when requiresDockerInDistro is set, and skips the install if it's not available" {
        # Regression guard for the actual reported bug: Docker Desktop installed but WSL
        # integration not enabled for Debian - running the install anyway just fails deep inside
        # the script with a generic "command not found" that doesn't point at the real cause.
        Mock Test-WinUtilDockerAvailableInWSL { [pscustomobject]@{ Available = $false; Reason = "docker not reachable - enable WSL integration" } }

        $package = [pscustomobject]@{ Key = "olivetin"; content = "Olivetin"; distro = "Debian"; command = "docker run hello"; requiresDockerInDistro = $true }
        Install-WinUtilWSLCommand -Action Install -Packages @($package)

        Should -Invoke -CommandName Test-WinUtilDockerAvailableInWSL -Times 1 -Exactly -ParameterFilter { $Distro -eq "Debian" }
        Should -Invoke -CommandName Write-WinUtilLog -Times 1 -Exactly -ParameterFilter {
            $Level -eq "ERROR" -and $Message -eq "Skipping Olivetin install - docker not reachable - enable WSL integration"
        }
        Should -Invoke -CommandName wsl -Times 0 -Exactly
        Should -Invoke -CommandName Set-WinUtilNoBomFileContent -Times 0 -Exactly
    }

    It "proceeds normally when requiresDockerInDistro is set and docker is available" {
        Mock Test-WinUtilDockerAvailableInWSL { [pscustomobject]@{ Available = $true; Reason = $null } }

        $package = [pscustomobject]@{ Key = "olivetin"; content = "Olivetin"; distro = "Debian"; command = "docker run hello"; requiresDockerInDistro = $true }
        Install-WinUtilWSLCommand -Action Install -Packages @($package)

        Should -Invoke -CommandName Write-WinUtilLog -Times 1 -Exactly -ParameterFilter { $Message -eq "Olivetin install completed." }
    }

    It "does not check docker availability for Uninstall, even when requiresDockerInDistro is set" {
        # If docker was reachable when this installed, gating the cleanup step on it too would
        # only ever block the user from removing something, for no benefit.
        Mock Test-WinUtilDockerAvailableInWSL { [pscustomobject]@{ Available = $false; Reason = "n/a" } }

        $package = [pscustomobject]@{ Key = "olivetin"; content = "Olivetin"; distro = "Debian"; uninstallCommand = "docker rm -f olivetin"; requiresDockerInDistro = $true }
        Install-WinUtilWSLCommand -Action Uninstall -Packages @($package)

        Should -Invoke -CommandName Test-WinUtilDockerAvailableInWSL -Times 0 -Exactly
        Should -Invoke -CommandName Write-WinUtilLog -Times 1 -Exactly -ParameterFilter { $Message -eq "Olivetin uninstall completed." }
    }

    It "shows an upgrade-instructions dialog and skips re-running install when the package is already installed" {
        # Regression guard for a real bug: re-running Olivetin's install command a second time
        # fails outright (its bootstrap container's name is already taken by the first install's
        # stopped-but-not-removed container) - Olivetin/Portainer are meant to be upgraded
        # through Portainer's own UI anyway, so this replaces the doomed re-run with a dialog.
        Mock Test-WinUtilWSLCommandInstalled { $true }

        $package = [pscustomobject]@{
            Key = "olivetin"; content = "Olivetin"; distro = "Debian"; command = "docker run hello"
            installCheckCommand = "docker inspect olivetin"; upgradeInstructions = "Use Portainer at http://localhost:9000 to upgrade."
        }
        Install-WinUtilWSLCommand -Action Install -Packages @($package)

        Should -Invoke -CommandName wsl -Times 0 -Exactly
        Should -Invoke -CommandName Show-WinUtilMessage -Times 1 -Exactly -ParameterFilter {
            $Message -eq "Use Portainer at http://localhost:9000 to upgrade." -and $Title -eq "Olivetin is already installed"
        }
        Should -Invoke -CommandName Write-WinUtilLog -Times 1 -Exactly -ParameterFilter {
            $Level -eq "WARN" -and $Message -like "Olivetin is already installed - not re-running install.*"
        }
    }

    It "installs normally when the package declares upgradeInstructions but isn't installed yet" {
        Mock Test-WinUtilWSLCommandInstalled { $false }

        $package = [pscustomobject]@{
            Key = "olivetin"; content = "Olivetin"; distro = "Debian"; command = "docker run hello"
            installCheckCommand = "docker inspect olivetin"; upgradeInstructions = "Use Portainer to upgrade."
        }
        Install-WinUtilWSLCommand -Action Install -Packages @($package)

        Should -Invoke -CommandName wsl -Times 1 -Exactly
        Should -Invoke -CommandName Show-WinUtilMessage -Times 0 -Exactly
        Should -Invoke -CommandName Write-WinUtilLog -Times 1 -Exactly -ParameterFilter { $Message -eq "Olivetin install completed." }
    }

    It "installs normally when the package has no upgradeInstructions, regardless of installed state" {
        Mock Test-WinUtilWSLCommandInstalled { $true }

        $package = [pscustomobject]@{ Key = "somepkg"; content = "SomePkg"; distro = "Debian"; command = "docker run hello" }
        Install-WinUtilWSLCommand -Action Install -Packages @($package)

        Should -Invoke -CommandName wsl -Times 1 -Exactly
        Should -Invoke -CommandName Test-WinUtilWSLCommandInstalled -Times 0 -Exactly
        Should -Invoke -CommandName Show-WinUtilMessage -Times 0 -Exactly
    }

    It "does not show the upgrade-instructions dialog for Uninstall" {
        Mock Test-WinUtilWSLCommandInstalled { $true }

        $package = [pscustomobject]@{
            Key = "olivetin"; content = "Olivetin"; distro = "Debian"; uninstallCommand = "docker rm -f olivetin"
            installCheckCommand = "docker inspect olivetin"; upgradeInstructions = "Use Portainer to upgrade."
        }
        Install-WinUtilWSLCommand -Action Uninstall -Packages @($package)

        Should -Invoke -CommandName wsl -Times 1 -Exactly
        Should -Invoke -CommandName Show-WinUtilMessage -Times 0 -Exactly
    }
}

Describe "Test-WinUtilDockerAvailableInWSL" {
    BeforeEach {
        Mock wsl { $global:LASTEXITCODE = 0 }
        Mock Invoke-WinUtilWithTimeout { & $ScriptBlock @ArgumentList }
    }

    It "reports available when the docker CLI is present and the daemon is reachable" {
        $result = Test-WinUtilDockerAvailableInWSL -Distro "Debian"

        $result.Available | Should -BeTrue
        $result.Reason | Should -BeNullOrEmpty
    }

    It "reports a specific reason when the docker CLI isn't present" {
        # This is the actual reported scenario: Docker Desktop installed, but WSL integration
        # not enabled for the target distro, so "docker" doesn't exist there at all.
        Mock wsl { $global:LASTEXITCODE = 127 } -ParameterFilter { ($Arguments -join " ") -like "*command -v docker*" }

        $result = Test-WinUtilDockerAvailableInWSL -Distro "Debian"

        $result.Available | Should -BeFalse
        $result.Reason | Should -BeLike "*isn't available inside the Debian*"
        $result.Reason | Should -BeLike "*WSL Integration*"
    }

    It "reports a different, specific reason when the CLI exists but the daemon isn't reachable" {
        Mock wsl { $global:LASTEXITCODE = 0 } -ParameterFilter { ($Arguments -join " ") -like "*command -v docker*" }
        Mock wsl { $global:LASTEXITCODE = 1 } -ParameterFilter { ($Arguments -join " ") -like "*docker info*" }

        $result = Test-WinUtilDockerAvailableInWSL -Distro "Debian"

        $result.Available | Should -BeFalse
        $result.Reason | Should -BeLike "*can't reach the Docker daemon*"
    }
}
