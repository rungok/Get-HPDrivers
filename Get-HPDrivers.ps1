# HP SoftPaq Inventory
# Output: C:\SWSetup\HP_SoftPaq_Inventory.csv

function Get-InfFriendlyName {
    param(
        [string]$InfPath
    )

    $Content = Get-Content $InfPath -ErrorAction SilentlyContinue

    #
    # Build string table
    #
    $Strings = @{}

    foreach ($Line in $Content)
    {
        if ($Line -match '^\s*([A-Za-z0-9._-]+)\s*=\s*"([^"]+)"')
        {
            $Strings[$Matches[1]] = $Matches[2]
        }
    }

    #
    # Firmware packages
    #
    if ($Strings.ContainsKey('FirmwareDesc'))
    {
        return $Strings['FirmwareDesc']
    }

    $FirmwareDesc = $Content |
        Select-String '^FirmwareDesc\s*=' |
        Select-Object -First 1

    if ($FirmwareDesc)
    {
        return (($FirmwareDesc.Line -split '=',2)[1]).Trim().Trim('"')
    }

    #
    # Prefer FriendlyName
    #
    $Friendly = $Strings.GetEnumerator() |
        Where-Object Key -match '\.FriendlyName$' |
        Select-Object -First 1

    if ($Friendly)
    {
        return $Friendly.Value
    }

    #
    # Then DeviceDesc
    #
    $DeviceDesc = $Strings.GetEnumerator() |
        Where-Object Key -match '\.DeviceDesc$' |
        Select-Object -First 1

    if ($DeviceDesc)
    {
        return $DeviceDesc.Value
    }

    #
    # Direct DeviceName=
    #
    $Hit = $Content |
        Select-String '^DeviceName\s*=' |
        Select-Object -First 1

    if ($Hit)
    {
        return (($Hit.Line -split '=',2)[1]).Trim().Trim('"')
    }

    #
    # Direct FriendlyName=
    #
    $Hit = $Content |
        Select-String '^FriendlyName\s*=' |
        Select-Object -First 1

    if ($Hit)
    {
        return (($Hit.Line -split '=',2)[1]).Trim().Trim('"')
    }

    #
    # Direct DeviceDesc=
    #
    $Hit = $Content |
        Select-String '^DeviceDesc\s*=' |
        Select-Object -First 1

    if ($Hit)
    {
        return (($Hit.Line -split '=',2)[1]).Trim().Trim('"')
    }

    #
    # Fallback
    #
    return (Get-Item $InfPath).BaseName
}

function Get-InfVersion {
    param(
        [string]$InfPath
    )

    $Line = Get-Content $InfPath |
        Select-String '^DriverVer\s*=' |
        Select-Object -First 1

    if ($Line)
    {
        $Value = ($Line.Line -replace '^DriverVer\s*=\s*','').Trim()

        if ($Value -match ',')
        {
            return ($Value -split ',')[-1].Trim()
        }

        return $Value
    }

    return $null
}

function Get-InfManufacturer {
    param(
        [string]$InfPath
    )

    $Content = Get-Content $InfPath -ErrorAction SilentlyContinue

    #
    # Build variable lookup table
    #
    $Strings = @{}

    foreach ($Line in $Content)
    {
        if ($Line -match '^\s*([A-Za-z0-9._-]+)\s*=\s*"?(.*?)"?\s*$')
        {
            $Strings[$Matches[1]] = $Matches[2]
        }
    }

    $Line = $Content |
        Select-String '^ManufacturerName\s*=' |
        Select-Object -First 1

    if (-not $Line)
    {
        $Line = $Content |
            Select-String '^Provider\s*=' |
            Select-Object -First 1
    }

    if ($Line)
    {
        $Value = (($Line.Line -split '=',2)[1]).Trim().Trim('"')

        #
        # Resolve %Provider%
        #
        if ($Value -match '^%(.+)%$')
        {
            $Key = $Matches[1]

            if ($Strings.ContainsKey($Key))
            {
                return $Strings[$Key]
            }
        }

        return $Value
    }

    return $null
}

$Results = [System.Collections.Generic.List[object]]::new()

foreach ($Folder in Get-ChildItem 'C:\SWSetup' -Directory -Filter 'sp*')
{
    #
    # CVA metadata
    #
    $CVA = Get-ChildItem $Folder.FullName -Recurse -Filter *.cva -ErrorAction SilentlyContinue |
           Select-Object -First 1

    if ($CVA)
    {
        $Content = Get-Content $CVA.FullName

        $Name = (
            $Content |
            Select-String '^US=' |
            Select-Object -First 1
        ).Line -replace '^US=', ''

        $Version = (
            $Content |
            Select-String '^Version=' |
            Select-Object -First 1
        ).Line -replace '^Version=', ''

        $Vendor = (
            $Content |
            Select-String '^VendorName=' |
            Select-Object -First 1
        ).Line -replace '^VendorName=', ''

        $Category = (
            $Content |
            Select-String '^Category=' |
            Select-Object -First 1
        ).Line -replace '^Category=', ''

        $Results.Add(
            [PSCustomObject]@{
                SoftPaq  = $Folder.Name
                Name     = $Name
                Version  = $Version
                Vendor   = $Vendor
                Category = $Category
                Source   = 'CVA'
                File     = $CVA.Name
            }
        )

        continue
    }

    #
    # INF metadata
    #
    $INFs = Get-ChildItem $Folder.FullName -Recurse -Filter *.inf -ErrorAction SilentlyContinue

    if ($INFs)
    {
        foreach ($INF in $INFs)
        {
            #
            # Skip wrapper extension packages
            #
            if (
                $INF.BaseName -match '_ext_' -or
                $INF.BaseName -match 'Extension$'
            )
            {
                continue
            }

            $Results.Add(
                [PSCustomObject]@{
                    SoftPaq  = $Folder.Name
                    Name     = Get-InfFriendlyName $INF.FullName
                    Version  = Get-InfVersion $INF.FullName
                    Vendor   = Get-InfManufacturer $INF.FullName
                    Category = 'Driver'
                    Source   = 'INF'
                    File     = $INF.Name
                }
            )
        }

        continue
    }

    #
    # APPX packages
    #
    $APPX = Get-ChildItem $Folder.FullName -Recurse -Filter *.appx -ErrorAction SilentlyContinue |
            Select-Object -First 1

    if ($APPX)
    {
        try
        {
            Add-Type -AssemblyName System.IO.Compression.FileSystem

            $Zip = [IO.Compression.ZipFile]::OpenRead($APPX.FullName)

            $Manifest = $Zip.Entries |
                        Where-Object Name -eq 'AppxManifest.xml'

            if ($Manifest)
            {
                $Reader = [IO.StreamReader]::new($Manifest.Open())
                $Xml = [xml]$Reader.ReadToEnd()

                $Results.Add(
                    [PSCustomObject]@{
                        SoftPaq  = $Folder.Name
                        Name     = $Xml.Package.Properties.DisplayName
                        Version  = $Xml.Package.Identity.Version
                        Vendor   = ''
                        Category = 'APPX Package'
                        Source   = 'APPX'
                        File     = $APPX.Name
                    }
                )
            }

            $Zip.Dispose()
        }
        catch {}
        
        continue
    }

    #
    # EXE fallback
    #
    $EXE = Get-ChildItem $Folder.FullName -Recurse -Filter *.exe -ErrorAction SilentlyContinue |
           Sort-Object Length -Descending |
           Select-Object -First 1

    if ($EXE)
    {
        $Results.Add(
            [PSCustomObject]@{
                SoftPaq  = $Folder.Name
                Name     = $EXE.VersionInfo.ProductName
                Version  = $EXE.VersionInfo.ProductVersion
                Vendor   = $EXE.VersionInfo.CompanyName
                Category = 'Application'
                Source   = 'EXE'
                File     = $EXE.Name
            }
        )
    }
}

#
# Remove duplicates
#
$Results = $Results |
    Sort-Object SoftPaq, Name, Version |
    Group-Object SoftPaq, Name, Version |
    ForEach-Object {
        $_.Group | Select-Object -First 1
    } |
    Sort-Object SoftPaq, Name

#
# Display
#
$Results | Format-Table -AutoSize

#
# Export
#
$CsvFile = 'C:\SWSetup\HP_SoftPaq_Inventory.csv'

$Results | Export-Csv `
    -Path $CsvFile `
    -NoTypeInformation `
    -Encoding UTF8

Write-Host ""
Write-Host "Inventory written to: $CsvFile" -ForegroundColor Green