param(    
    [Parameter(Mandatory=$false)]
    [string]$CredentialOutputPath = ".\auth_credentials.json",

    [Parameter(Mandatory=$false)]
    [string]$PermissionFilePath = ".\permissions.json",

    [Parameter(Mandatory=$false)]
    [string]$GetEntraPermissionID,
    
    [Parameter(Mandatory=$false)]
    [string]$ResourceId,

    [Parameter(Mandatory=$false)]
    [string]$GetEntraResourceID,

    [Parameter(Mandatory=$false)]
    [switch]$ListEntraResources,

    [Parameter(Mandatory=$false)]
    [string]$Filter,

    [Parameter(Mandatory=$false)]
    [switch]$BrowserLogin = $false
)

function Load-Permissions {
    # Load required permissions from permissions.json
    if (Test-Path $PermissionFilePath) {
        Write-Host "Loading $PermissionFilePath..." -ForegroundColor Yellow
        
        # ZWINGEND: Als Hashtabelle einlesen
        $Permissions = Get-Content $PermissionFilePath | ConvertFrom-Json -AsHashtable -Depth 100
        
        # Syntax-Wechsel zu Hashtabellen-Abfragen ['...']
        if ($Permissions['EntraApplication'] -and $Permissions['EntraApplication']['Permission']) {
            foreach ($permission in $Permissions['EntraApplication']['Permission']) {
                
                if ($permission['ResourceAppId'] -and $permission['ResourceAppId'] -notmatch '^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$') {
                    Write-Host "Converting resource name '$($permission['ResourceAppId'])' to ID..." -ForegroundColor Yellow
                    $resourceId = Get-EntraResourceID -ResourceName $permission['ResourceAppId']
                    if ($resourceId) {
                        $permission['ResourceAppId'] = $resourceId
                    } else {
                        Write-Error "Failed to get resource ID"
                        exit 1
                    }
                }
                
                if ($permission['ResourceAccess']) {
                    foreach ($access in $permission['ResourceAccess']) {
                        if ($access['Id'] -and $access['Id'] -notmatch '^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$') {
                            Write-Host "Converting permission name '$($access['Id'])' to ID..." -ForegroundColor Yellow
                            $permissionId = Get-EntraPermissionID -PermissionName $access['Id'] -ResourceId $permission['ResourceAppId']
                            if ($permissionId) {
                                $access['Id'] = [string]$permissionId
                            } else {
                                Write-Error "Failed to get permission ID"
                                exit 1
                            }
                        } else {
                            $access['Id'] = [string]$access['Id']
                        }
                    }
                }
            }
        }
        return $Permissions
    } else {
        Write-Error "$PermissionFilePath not found. This file is required to define the necessary permissions."
        exit 1
    }
}

# Function to connect to Microsoft Entra
function Connect-ToMicrosoftEntra {    
    Write-Host "Connecting to Microsoft Entra..." -ForegroundColor Yellow
    
    try {
        try {
            if (Get-EntraContext -ErrorAction SilentlyContinue) {
                Write-Host "Already connected to Microsoft Entra" -ForegroundColor Green
                return $true
            }
        }
        catch {
            # Ignore errors if no existing session
        }

        $scopes = @(
            "Application.ReadWrite.All",
            "AppRoleAssignment.ReadWrite.All",
            "Directory.Read.All"
        )
        if ($BrowserLogin) {
            Connect-Entra -NoWelcome -UseDeviceCode -Scopes $scopes 6>&1 | Out-Host
        } else {
            Connect-Entra -NoWelcome -Scopes $scopes
        }
        $context = Get-EntraContext
        Write-Host "✓ Successfully connected to Microsoft Entra" -ForegroundColor Green
        Write-Host "  Account: $($context.Account)" -ForegroundColor Cyan
        Write-Host "  Tenant: $($context.TenantId)" -ForegroundColor Cyan
        return $true
    }
    catch {
        Write-Error "Failed to connect to Microsoft Entra: $_"
        return $false
    }
}

# Function to connect to Microsoft Exchange Online
function Connect-ToMicrosoftExchangeOnline {
    Write-Host "Connecting to Microsoft Exchange Online..." -ForegroundColor Yellow

    try {
        if ($BrowserLogin) {
            Connect-ExchangeOnline -ShowBanner:$false -Device
        } else {
            Connect-ExchangeOnline -ShowBanner:$false
        }
        Write-Host "✓ Successfully connected to Microsoft Exchange Online" -ForegroundColor Green
        return $true
    }
    catch {
        Write-Error "Failed to connect to Microsoft Exchange Online: $_"
        return $false
    }
}

function Find-EntraApplicationServicePrincipal {
    param(
        [Parameter(Mandatory=$true)]
        [string]$DisplayName
    )

    $escapedDisplayName = $DisplayName.Replace("'", "''")
    $apps = @(Get-EntraServicePrincipal -Filter "DisplayName eq '$escapedDisplayName'" -ErrorAction Stop)
    if ($apps.Count -eq 0) {
        throw "Failed to find Entra application with name '$DisplayName'."
    }
    if ($apps.Count -gt 1) {
        throw "Multiple Entra applications found with name '$DisplayName'; use a unique EntraAppName."
    }

    return $apps[0]
}

function Get-OrCreateExchangeOnlineServicePrincipal {
    param(
        [Parameter(Mandatory=$true)]
        [object]$EntraApp,
        [Parameter(Mandatory=$true)]
        [string]$DisplayName
    )

    # Match by AppId because display-name lookups may not resolve consistently.
    $exoServicePrincipals = @(Get-ServicePrincipal -Identity ([string]$EntraApp.AppId) -ErrorAction SilentlyContinue |
        Where-Object { $_.AppId -eq [string]$EntraApp.AppId })
    if ($exoServicePrincipals.Count -gt 1) {
        throw "Multiple Exchange Online service principals found for AppId '$($EntraApp.AppId)'."
    }
    if ($exoServicePrincipals.Count -eq 0) {
        Write-Host "Creating service principal for Exchange Online permissions..." -ForegroundColor Yellow
        $exoServicePrincipal = New-ServicePrincipal -AppId ([string]$EntraApp.AppId) -ObjectId ([string]$EntraApp.Id) -DisplayName $DisplayName -ErrorAction Stop
        if (!$exoServicePrincipal) {
            throw "Failed to create service principal for Exchange Online permissions."
        }
        return $exoServicePrincipal
    }

    Write-Host "Service principal '$DisplayName' for Exchange Online permissions already exists, using existing one..." -ForegroundColor Yellow
    return $exoServicePrincipals[0]
}

function Assert-NoTenantWideGraphMailSend {
    param(
        [Parameter(Mandatory=$true)]
        [object]$EntraApp
    )

    $graphAppId = "00000003-0000-0000-c000-000000000000"
    $graphServicePrincipals = @(Get-EntraServicePrincipal -Filter "AppId eq '$graphAppId'" -ErrorAction Stop)
    if ($graphServicePrincipals.Count -ne 1) {
        throw "Expected one Microsoft Graph service principal while checking existing Mail.Send grants."
    }

    $graphMailSendRoles = @($graphServicePrincipals[0].AppRoles | Where-Object {
        $_.Value -eq "Mail.Send" -and $_.AllowedMemberTypes -contains "Application"
    })
    if ($graphMailSendRoles.Count -eq 0) {
        throw "Could not find the Microsoft Graph application role Mail.Send."
    }

    $assignments = @(Get-EntraServicePrincipalAppRoleAssignment -ServicePrincipalId $EntraApp.Id -All -ErrorAction Stop)
    $tenantWideAssignments = @($assignments | Where-Object {
        $_.ResourceId -eq $graphServicePrincipals[0].Id -and
        $graphMailSendRoles.Id -contains $_.AppRoleId
    })
    if ($tenantWideAssignments.Count -gt 0) {
        throw "App '$($EntraApp.DisplayName)' already has tenant-wide Microsoft Graph Mail.Send. Remove that app-role assignment and its admin consent before applying scoped Exchange Online Mail.Send."
    }
}

# Function to get the ID of an Entra Resource from the name
function Get-EntraResourceID {
    param(
        [Parameter(Mandatory=$true)]
        [string]$ResourceName
    )

    Write-Host "Getting Entra Resource ID for: $ResourceName" -ForegroundColor Yellow

    try {
        $graphServicePrincipal = Get-EntraServicePrincipal -Filter "DisplayName eq '$ResourceName'"
        if ($graphServicePrincipal) {
            Write-Host "✓ Found Entra Resource ID for '$ResourceName': $($graphServicePrincipal.Id)" -ForegroundColor Green
            Write-Host "✓ Found Entra Resource AppID for '$ResourceName': $($graphServicePrincipal.AppId)" -ForegroundColor Green
            return $graphServicePrincipal.AppId
        } else {
            Write-Warning "Entra Resource '$ResourceName' not found."
            return $null
        }
    }
    catch {
        Write-Error "Failed to get Entra Resource ID: $_"
        return $null
    }
}

# Function to get the ID of an Entra Permission from the name
function Get-EntraPermissionID {
    param(
        [Parameter(Mandatory=$true)]
        [string]$PermissionName,

        [Parameter(Mandatory=$true)]
        [string]$ResourceId
    )

    Write-Host "Getting Entra Permission ID for: $PermissionName" -ForegroundColor Yellow

    try {
        $graphServicePrincipal = Get-EntraServicePrincipal -Filter "AppId eq '$ResourceId'"
        
        # Split permission names by comma or semicolon
        $permissionNames = $PermissionName -split '[,;]' | ForEach-Object { $_.Trim() }
        
        $permissionIds = @()
        foreach ($permName in $permissionNames) {
            $permission = ($graphServicePrincipal.AppRoles | Where-Object { $_.Value -eq $permName })
            if ($permission) {
                $permissionIds += $permission.Id
                Write-Host "✓ Found permission '$permName': $($permission.Id)" -ForegroundColor Green
            } else {
                Write-Warning "Permission '$permName' not found."
            }
        }
        
        if ($permissionIds.Count -gt 0) {
            return $permissionIds
        } else {
            Write-Error "No valid permissions found."
            return $null
        }
    }
    catch {
        Write-Error "Failed to get Entra Permission ID: $_"
        return $null
    }
}

# Function to create app registration using Microsoft.Entra.Applications
function New-EntraAppRegistration {
    param(
        [Parameter(Mandatory=$true)]
        [string]$DisplayName,
        [Parameter(Mandatory=$true)]
        [AllowEmptyCollection()]
        [array]$EntraPermissions,
        [int]$SecretLifetimeMonths = 0
    )
    
    if ($SecretLifetimeMonths -lt 0) {
        throw "SecretLifetimeMonths must be greater than or equal to 0."
    }

    Write-Host "Creating app registration: $DisplayName" -ForegroundColor Yellow
    
    try {
        # Create the app registration using Microsoft.Entra.Applications
        $appParams = @{
            DisplayName = $DisplayName
        }
        if ($EntraPermissions.Count -gt 0) {
            $appParams.RequiredResourceAccess = $EntraPermissions
        }
        
        $app = New-EntraApplication @appParams
        if (!$app) {
            return $null
        }

        Write-Host "✓ App registration created successfully" -ForegroundColor Green
        Write-Host "  Application ID: $($app.AppId)" -ForegroundColor Cyan
        Write-Host "  Object ID: $($app.Id)" -ForegroundColor Cyan

        # Create a Service Principal for the app registration
        $graphServicePrincipal = New-EntraServicePrincipal -AppId $app.AppId
        if (!$graphServicePrincipal) {
            return $null
        }

        Write-Host "✓ Service Principal created successfully" -ForegroundColor Green
        Write-Host "  Service Principal Object ID: $($graphServicePrincipal.Id)" -ForegroundColor Cyan

        # Grant admin consent only for app roles.
        # Delegated scopes belong in RequiredResourceAccess, but they are not assigned with app role assignment.
        $appRoles = @()
        foreach ($permission in $EntraPermissions) {
            $tmp = @()
            foreach ($role in $permission.ResourceAccess) {
                if ($role.Type -eq 'Role') {
                    $tmp += $role.Id
                }
            }

            if ($tmp.Count -gt 0) {
                $appRoles += @{
                    ResourceAppId = $permission.ResourceAppId
                    ResourceAccess = $tmp
                }
            }
        }

        # Grant admin consent for each app role
        foreach ($appRole in $appRoles) {
            $graphApiId = $appRole.ResourceAppId
            $ResourceId = (Get-EntraServicePrincipal -Filter "AppId eq '$graphApiId'").Id
            foreach ($roleId in $appRole.ResourceAccess) {
                $adminConsent = New-EntraServicePrincipalAppRoleAssignment -PrincipalId $graphServicePrincipal.Id -ServicePrincipalId $graphServicePrincipal.Id -ResourceId $ResourceId -Id $roleId
                if (!$adminConsent) {
                    return $null
                }
            }
        }

        Write-Host "✓ Admin consent granted successfully" -ForegroundColor Green 

        $credentials = @{
            AppId = $app.AppId
            ObjectId = $app.Id
            TenantId = (Get-EntraContext).TenantId
        }

        if ($SecretLifetimeMonths -gt 0) {
            $secretDescription = "Generated by https://github.com/DATA-Systems/create-entra-app - $(Get-Date -Format 'yyyy-MM-dd')"
            $secretEndDate = (Get-Date).AddMonths($SecretLifetimeMonths)

            $passwordCredential = @{
                DisplayName = $secretDescription
                EndDateTime = $secretEndDate
            }

            $secret = New-EntraApplicationPassword -ObjectId $app.Id -PasswordCredential $passwordCredential
            if (!$secret) {
                return $null
            }

            Write-Host "✓ Client secret created successfully" -ForegroundColor Green
            Write-Host "  Secret expires: $secretEndDate" -ForegroundColor Cyan
            Write-Host "  Secret lifetime: $SecretLifetimeMonths months" -ForegroundColor Cyan

            $credentials.ClientSecret = $secret.SecretText
            $credentials.SecretId = $secret.KeyId
            $credentials.ExpiryDate = $secretEndDate
        } else {
            Write-Host "Client secret creation skipped (SecretLifetimeMonths is not greater than 0)." -ForegroundColor Yellow
        }

        return $credentials
    }
    catch {
        Write-Error "Failed to create app registration: $_"
        return $null
    }
}

# Function to save credentials to file (compatible with get-ios-information.ps1)
function Save-Credentials {
    param(
        [hashtable]$Credentials,
        [string]$FilePath,
        [string]$Name
    )
    
    Write-Host "Saving credentials to: $FilePath" -ForegroundColor Yellow
    
    try {
        $credentialsJson = [ordered]@{
            TenantId = $Credentials.TenantId
            ClientId = $Credentials.AppId
            AppName = $Name
        }

        if ($Credentials.ContainsKey("ClientSecret")) {
            $credentialsJson.AuthType = "ClientSecret"
            $credentialsJson.ClientSecret = $Credentials.ClientSecret
            $credentialsJson.SecretExpires = $Credentials.ExpiryDate.ToUniversalTime().ToString("yyyy-MM-ddTHH:mm:ss.fffZ")
        }

        $credentialsJson.CreatedDate = (Get-Date).ToUniversalTime().ToString("yyyy-MM-ddTHH:mm:ss.fffZ")
        $credentialsJson.OpenIDConnectMetadataUrl = "https://login.microsoftonline.com/$($Credentials.TenantId)/v2.0/.well-known/openid-configuration"
        $credentialsJson = $credentialsJson | ConvertTo-Json
        
        $credentialsJson | Out-File -FilePath $FilePath -Encoding UTF8
        Write-Host "✓ Credentials saved successfully" -ForegroundColor Green
        
        return $true
    }
    catch {
        Write-Error "Failed to save credentials: $_"
        return $false
    }
}

# Main execution
try {
    $modules = @(
        "Microsoft.Entra",
        "ExchangeOnlineManagement"
        )

    Write-Host "Starting required module installation..." -ForegroundColor Yellow
    # install and import required modules
    foreach ($module in $modules) {
        if (-not (Get-Module -ListAvailable -Name $module)) {
            Write-Host "Installing module: $module" -ForegroundColor Yellow
            Install-Module -Name $module -AllowClobber
        }
        Write-Host "Importing module: $module" -ForegroundColor Yellow
        if (-not (Get-Module -Name $module)) {
            Import-Module $module
        }
    }

    # Connect to entra as it is always needed
    if (!(Connect-ToMicrosoftEntra)) {
        throw "Failed to connect to Microsoft Entra"
    }

    # GetEntraResourceID
    if ($GetEntraResourceID) {
        $ResourceId = Get-EntraResourceID -ResourceName $GetEntraResourceID
        if ($ResourceId) {
            if (!$GetEntraPermissionID) {
                exit 0
            }
        } else {
            Write-Error "Failed to retrieve Entra Resource ID for '$GetEntraResourceID'"
            exit 1
        }
    }

    # GetEntraPermissionID
    if ($GetEntraPermissionID) {
        if (!$ResourceId) {
            Write-Error "Resource ID is required to get permission ID, give it with -ResourceId"
            exit 1
        }

        $permissionId = Get-EntraPermissionID -PermissionName $GetEntraPermissionID -ResourceId $ResourceId
        if ($permissionId) {
            exit 0
        } else {
            Write-Error "Failed to retrieve Entra Permission ID for '$GetEntraPermissionID'"
            exit 1
        }
    }

    # if $PermissionFilePath is default and file is not present write help message and exit
    if ($PermissionFilePath -eq ".\permissions.json" -and -not (Test-Path $PermissionFilePath)) {
        Write-Host "The default file ($PermissionFilePath) is not present. Please use: .\create-entra-app.ps1 -PermissionFilePath <path_to_permissions_file>" -ForegroundColor Yellow
        Write-Host "Other options are explained in the readme file." -ForegroundColor Yellow
        exit 0
    }

    if ($ListEntraResources) {
        if ($Filter) {
            $resources = @(Get-EntraServicePrincipal -All | Where-Object { $_.DisplayName -like "*$Filter*" } | Select-Object DisplayName, Id, AppId)
        } else {
            $resources = @(Get-EntraServicePrincipal -All | Select-Object DisplayName, Id, AppId)
        }

        if ($resources.Count -eq 0) {
            Write-Error "No Entra resources found."
            exit 1
        }

        for ($index = 0; $index -lt $resources.Count; $index++) {
            Write-Host ("{0}. {1} (AppId: {2})" -f ($index + 1), $resources[$index].DisplayName, $resources[$index].AppId) -ForegroundColor Cyan
        }
        
        $selection = Read-Host "Enter the number of the resource you want to select (or 'q' to quit)"
        if ($selection -match '^\d+$' -and [int]$selection -ge 1 -and [int]$selection -le $resources.Count) {
            $selectedResource = $resources[[int]$selection - 1]
            $ResourceId = $selectedResource.AppId
            Write-Host "Selected: $($selectedResource.DisplayName)" -ForegroundColor Green
            Write-Host "AppId: $($selectedResource.AppId)" -ForegroundColor Yellow
            Write-Host "ObjectId: $($selectedResource.Id)" -ForegroundColor Yellow

            # Ask if user wants to list all permissions assigned to the app
            $listPermissions = Read-Host "Do you want to list all permissions assigned to this app? (y/n)"
            if ($listPermissions -eq 'y' -or $listPermissions -eq 'yes') {
                Write-Host "`nListing permissions for: $($selectedResource.DisplayName)" -ForegroundColor Cyan
                $principal = Get-EntraServicePrincipal -Filter "AppId eq '$($selectedResource.AppId)'"
                $principal | ForEach-Object {
                    $_.AppRoles | ForEach-Object {
                        Write-Host "  - $($_.Value): $($_.DisplayName) (ID: $($_.Id))" -ForegroundColor White
                    }
                }
            }

            exit 0
        } elseif ($selection -eq 'q' -or $selection -eq 'quit') {
            Write-Host "Exiting..." -ForegroundColor Yellow
            exit 0
        } else {
            Write-Error "Invalid selection. Please enter a number between 1 and $($resources.Count)"
            exit 1
        }

    }

    $Permissions = Load-Permissions
    if (!$Permissions) {
        throw "Failed to load permissions"
    }

    if ($Permissions.EntraApplication) {
        $entraPermissions = @()
        if ($Permissions.EntraApplication.Permission) {
            $entraPermissions = @($Permissions.EntraApplication.Permission)
        }
        $secretLifetimeMonths = 0
        if ($Permissions.EntraApplication.ContainsKey("SecretLifetimeMonths")) {
            $secretLifetimeMonths = $Permissions.EntraApplication.SecretLifetimeMonths
        }
        $appInfo = New-EntraAppRegistration -DisplayName $Permissions.EntraApplication.Name -EntraPermissions $entraPermissions -SecretLifetimeMonths $secretLifetimeMonths
        if (!$appInfo) {
            throw "Failed to create app registration"
        }

        if (!(Save-Credentials -Credentials $appInfo -FilePath $CredentialOutputPath -Name $Permissions.EntraApplication.Name)) {
            throw "Failed to save credentials"
        }
    }

    if ($Permissions.ExchangeOnlinePermissions -or $Permissions.ExchangeOnlineAppPermissions) {
        if (!(Connect-ToMicrosoftExchangeOnline)) {
            throw "Failed to connect to Microsoft Exchange Online"
        }
    }

    if ($Permissions.ExchangeOnlinePermissions) {
        foreach ($permission in $Permissions.ExchangeOnlinePermissions) {
            if (-not $permission.UserPrincipalName -or -not $permission.AccessRights) {
                Write-Error "Invalid Exchange Online permission configuration"
                exit 1
            }

            if ($Permissions.EntraApplication) {
                $name = $Permissions.EntraApplication.Name
            } else {
                $name = $permission.EntraAppName
            }
            if (-not $name) {
                throw "No Entra application name found for ExchangeOnlinePermissions."
            }

            $app = Find-EntraApplicationServicePrincipal -DisplayName $name
            $exoServicePrincipal = Get-OrCreateExchangeOnlineServicePrincipal -EntraApp $app -DisplayName $name
            $mailbox = Add-MailboxPermission -AccessRights $permission.AccessRights -Identity $permission.UserPrincipalName -User $exoServicePrincipal.ObjectId -ErrorAction Stop
            if (!$mailbox) {
                throw "Failed to add mailbox permission for $($permission.UserPrincipalName)."
            }

            Write-Host "✓ Added mailbox permission for $($permission.UserPrincipalName) with access rights $($permission.AccessRights) for $($app.DisplayName)" -ForegroundColor Green

            # Update credentials file with Exchange Online UPNs
            if (Test-Path $CredentialOutputPath) {
                $existingCredentials = Get-Content $CredentialOutputPath | ConvertFrom-Json
                
                # Initialize ExchangeOnlineUPNs array if it doesn't exist
                if (-not $existingCredentials.ExchangeOnlineUPNs) {
                    $existingCredentials | Add-Member -MemberType NoteProperty -Name "ExchangeOnlineUPNs" -Value @()
                }
                
                # Add the UPN if it's not already in the array
                if ($existingCredentials.ExchangeOnlineUPNs -notcontains $permission.UserPrincipalName) {
                    $existingCredentials.ExchangeOnlineUPNs += $permission.UserPrincipalName
                }
                
                # Save updated credentials
                $existingCredentials | ConvertTo-Json | Out-File -FilePath $CredentialOutputPath -Encoding UTF8
                Write-Host "✓ Updated credentials file with UPN: $($permission.UserPrincipalName)" -ForegroundColor Green
            }
        }
    }

    if ($Permissions.ExchangeOnlineAppPermissions) {
        foreach ($permission in $Permissions.ExchangeOnlineAppPermissions) {
            if ([string]::IsNullOrWhiteSpace($permission.UserPrincipalName) -or
                [string]::IsNullOrWhiteSpace($permission.Role) -or
                $permission.Role -notmatch '^Application\s+') {
                throw "Invalid Exchange Online application permission configuration. UserPrincipalName and an Exchange application role (for example, 'Application Mail.Send') are required."
            }

            if ($Permissions.EntraApplication) {
                $name = $Permissions.EntraApplication.Name
            } else {
                $name = $permission.EntraAppName
            }
            if (-not $name) {
                throw "No Entra application name found for ExchangeOnlineAppPermissions."
            }

            $app = Find-EntraApplicationServicePrincipal -DisplayName $name
            if ($permission.Role -ieq "Application Mail.Send") {
                Assert-NoTenantWideGraphMailSend -EntraApp $app
            }
            $exoServicePrincipal = Get-OrCreateExchangeOnlineServicePrincipal -EntraApp $app -DisplayName $name
            $mailboxes = @(Get-EXOMailbox -Identity $permission.UserPrincipalName -Properties PrimarySmtpAddress -ErrorAction Stop)
            if ($mailboxes.Count -ne 1 -or -not $mailboxes[0].PrimarySmtpAddress) {
                throw "Expected one mailbox with a primary SMTP address for '$($permission.UserPrincipalName)'."
            }
            $mailbox = $mailboxes[0]
            $smtpAddress = $mailbox.PrimarySmtpAddress.ToString()
            $escapedSmtpAddress = $smtpAddress.Replace("'", "''")
            $recipientFilter = "PrimarySmtpAddress -eq '$escapedSmtpAddress'"

            $scopeIdentity = "$($app.AppId.ToLowerInvariant())|$($smtpAddress.ToLowerInvariant())"
            $scopeHash = [System.Security.Cryptography.SHA256]::HashData([System.Text.Encoding]::UTF8.GetBytes($scopeIdentity))
            $scopeKey = [System.Convert]::ToHexString($scopeHash).Substring(0, 16)
            $scopeName = "AppRBAC-$scopeKey"
            $assignmentName = "AppRBAC-$scopeKey-$($permission.Role -replace '[^A-Za-z0-9]', '')"

            $managementScope = Get-ManagementScope -Identity $scopeName -ErrorAction SilentlyContinue
            if ($managementScope) {
                if ($managementScope.RecipientRestrictionFilter -ne $recipientFilter) {
                    throw "Existing management scope '$scopeName' has a different recipient filter; refusing to reuse it."
                }
            } else {
                $managementScope = New-ManagementScope -Name $scopeName -RecipientRestrictionFilter $recipientFilter -ErrorAction Stop
                if (!$managementScope) {
                    throw "Failed to create Exchange Online management scope '$scopeName'."
                }
                Write-Host "✓ Created Exchange Online management scope '$scopeName' for $smtpAddress" -ForegroundColor Green
            }

            $role = Get-ManagementRole -Identity $permission.Role -ErrorAction Stop
            if (!$role) {
                throw "Exchange Online application role '$($permission.Role)' was not found."
            }

            $roleAssignment = Get-ManagementRoleAssignment -Identity $assignmentName -ErrorAction SilentlyContinue
            if (!$roleAssignment) {
                $roleAssignment = New-ManagementRoleAssignment -Name $assignmentName -Role $permission.Role -App ([string]$exoServicePrincipal.ObjectId) -CustomResourceScope $scopeName -ErrorAction Stop
                if (!$roleAssignment) {
                    throw "Failed to assign Exchange Online application role '$($permission.Role)' to '$name'."
                }
                Write-Host "✓ Assigned '$($permission.Role)' to '$name' within scope '$scopeName'" -ForegroundColor Green
            } elseif ($roleAssignment.Role -ne $permission.Role -or $roleAssignment.CustomResourceScope -ne $scopeName) {
                throw "Existing Exchange Online role assignment '$assignmentName' does not match the requested role and scope."
            } else {
                Write-Host "Exchange Online role assignment '$assignmentName' already exists." -ForegroundColor Yellow
            }

            $authorizationResult = Test-ServicePrincipalAuthorization -Identity ([string]$app.AppId) -Resource $smtpAddress -ErrorAction Stop
            Write-Host "Authorization test for ${smtpAddress}:" -ForegroundColor Cyan
            $authorizationResult | Format-Table -AutoSize | Out-Host
            if ($authorizationResult -and ($authorizationResult | Where-Object { $_.InScope -eq $false })) {
                Write-Warning "Exchange Online reports that $smtpAddress is not yet in scope. Allow time for permission changes to propagate, then test again."
            }
        }
    }
    
    Write-Host "✓ Script completed successfully!" -ForegroundColor Green
}
catch {
    $failureLocation = $_.InvocationInfo.PositionMessage
    if ($failureLocation) {
        Write-Error "Script failed: $($_.Exception.Message)`n$failureLocation"
    } else {
        Write-Error "Script failed: $($_.Exception.Message)"
    }
    exit 1
}
finally {
    # Disconnect from Microsoft Entra
    try {
        Disconnect-Entra -ErrorAction SilentlyContinue | Out-Null
        Write-Host "Disconnected from Microsoft Graph" -ForegroundColor Yellow
        Disconnect-ExchangeOnline -Confirm:$false | Out-Null
        Write-Host "Disconnected from Microsoft Exchange Online" -ForegroundColor Yellow
    }
    catch {
        # Ignore disconnection errors
    }
}