# create-entra-app

Script to create M365 Entra Apps.<br>
Needs an "permission.json" like the exmaples and creates an "auth_credentials.json" with ID´s and the ClientSecret.<br>
Also can gather IDs for named permissions.

## Requirements

[Powershell 7 (pwsh)](https://learn.microsoft.com/de-de/powershell/scripting/install/install-powershell-on-windows)

## Usage

### Create an Entra APP
`.\create-entra-app.ps1 [-PermissionFilePath .\permissions-emailrelay.json] [-CredentialOutputPath .\auth_credentials.json]`

#### Using Browser Authentifikation
We advise using the browser login to prevent to many accounts beeing logged into the windows profile.<br>
Also this bypasses WAV (interactive login in an spezial window) problems which often accour because of incompatible Powershell-Modules.
Login for Entra is needed two times.<br>
`.\create-entra-app.ps1 [-PermissionFilePath .\permissions-emailrelay.json] [-CredentialOutputPath .\auth_credentials.json] -Browserlogin`

### Get Permission ID´s (config supports names)

Get permission ID(s), if multiple seperated by comma (",")<br>
`.\create-entra-app.ps1 -GetEntraPermissionID "SMTP.SendAsApp,POP.AccessAsApp" -ResourceID 00000002-0000-0ff1-ce00-000000000000`

Get resource ID<br>
`.\create-entra-app.ps1 -GetEntraPermissionID SMTP.SendAsApp -ResourceID 00000002-0000-0ff1-ce00-000000000000`

Get both resource and permission ID(s), if multiple seperated by comma (",")<br>
`.\create-entra-app.ps1 -GetEntraPermissionID "SMTP.SendAsApp,POP.AccessAsApp" -GetEntraResourceID "Office 365 Exchange Online"`

## known problems

### Browser Auth: You have no access to that resource
The Microsoft Conditional Access Policy "Block device code flow" blocks the acces.<br>
Temporary deaktivate the policy or create an exeption.

### Get-ServicePrincipal: Object 'GDI' not found

**Error message (English):**
```text
The operation couldn't be performed because the object 'GDI' couldn't be found on 'X.X.PROD.OUTLOOK.COM'.
```
At the moment, this issue is known but not yet resolved. The error can occur during the validation or lookup of the Exchange Online service principal. Despite the error message, creation of the Exchange Online service principal and the required permissions is completed successfully and does not affect the functionality of the application.
