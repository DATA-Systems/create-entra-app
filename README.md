# Create Microsoft Entra apps

A PowerShell script for creating Microsoft Entra app registrations, assigning configured API permissions, granting consent for application permissions, and optionally configuring Exchange Online mailbox access or scoped application permissions.

The script writes the app and client-secret details to a JSON credentials file. It can also look up resource and permission IDs by name.

## Contents

- [Requirements](#requirements)
- [Quick start](#quick-start)
- [Permission configuration](#permission-configuration)
- [Look up resource and permission IDs](#look-up-resource-and-permission-ids)
- [Output and secret handling](#output-and-secret-handling)
- [Troubleshooting](#troubleshooting)

## Requirements

- PowerShell 7 or later (`pwsh`): [Install PowerShell](https://learn.microsoft.com/powershell/scripting/install/installing-powershell)
- An account authorized to create app registrations and grant the configured permissions in the target tenant.
- For mailbox permissions, an account authorized to manage the relevant Exchange Online mailboxes.
- For scoped application permissions, an account authorized to manage Exchange Online service principals, management scopes, and role assignments.

The script installs and imports the `Microsoft.Entra` and `ExchangeOnlineManagement` PowerShell modules if needed.

## Quick start

1. Choose and review a sample permission file, such as [`permissions-emailrelay.json`](permissions-emailrelay.json).
2. Update its application name, permissions, and any mailbox UPNs for your tenant if needed.
3. From the repository directory, run:

   ```powershell
   .\create-entra-app.ps1 `
     -PermissionFilePath .\permissions-emailrelay.json `
     -CredentialOutputPath .\auth_credentials.json `
     -BrowserLogin
   ```

`-BrowserLogin` uses device-code sign-in for Microsoft Entra and Exchange Online. Use it when the regular interactive sign-in flow causes issues, such as problems with the PowerShell authentication window or multiple signed-in accounts. Omit it to use the standard interactive sign-in flow; device-code sign-in may be blocked by your organization's Conditional Access policy.

The script connects to Microsoft Entra, creates the app registration and service principal, applies the configured permissions, and writes credentials to the output path. If the file configures Exchange Online permissions, the script also connects to Exchange Online and applies them. You may need to sign in separately to Microsoft Entra and Exchange Online.

> [!IMPORTANT]
> Review every requested permission before running the script. It can grant tenant-wide application permissions and admin consent; only request permissions the application needs.

## Permission configuration

Permission files are JSON. The `EntraApplication` section creates an app registration. Each item in `Permission` identifies a resource and its requested permissions:

| Property | Purpose |
| --- | --- |
| `Name` | Display name for the app registration. |
| `SecretLifetimeMonths` | Client-secret lifetime in months. |
| `Permission` | Optional list of Entra API permissions. Omit it or use an empty array when the app has no Entra API permissions. |
| `ResourceAppId` | Resource application ID, or a resource display name such as `Microsoft Graph`. |
| `ResourceAccess` | Permissions requested from that resource. |
| `ResourceAccess[].Id` | Permission ID. App-role values can also be given by name (for example, `Mail.Send`). |
| `ResourceAccess[].Type` | `Role` for an application permission or `Scope` for a delegated permission. |

Example:

```json
{
  "EntraApplication": {
    "Name": "Example application",
    "SecretLifetimeMonths": 12,
    "Permission": [
      {
        "ResourceAppId": "Microsoft Graph",
        "ResourceAccess": [
          {
            "Id": "Mail.Send",
            "Type": "Role"
          }
        ]
      }
    ]
  }
}
```

For Exchange Online mailbox access, add an `ExchangeOnlinePermissions` array. The app created in the same file is used for these entries:

| Property | Purpose |
| --- | --- |
| `UserPrincipalName` | Mailbox UPN to grant access to. |
| `AccessRights` | Exchange mailbox access right to grant, such as `FullAccess`. |
| `EntraAppName` | Existing app's display name. Include this when granting mailbox access to an app defined outside this permission file; omit it when `EntraApplication` is defined in the same file. |

```json
{
  "EntraApplication": {
    "Name": "Example application",
    "SecretLifetimeMonths": 12
  },
  "ExchangeOnlinePermissions": [
    {
      "UserPrincipalName": "user@example.com",
      "AccessRights": "FullAccess"
    }
  ]
}
```

For mailbox-scoped application access, use `ExchangeOnlineAppPermissions` instead. Each entry creates or reuses an Exchange Online management scope for the specified mailbox and assigns an Exchange application role to the app:

| Property | Purpose |
| --- | --- |
| `UserPrincipalName` | Mailbox UPN to include in the scope. |
| `Role` | Exchange Online application role, such as `Application Mail.Send`. |
| `EntraAppName` | Existing app's display name. Include this when the app is defined outside this permission file; omit it when `EntraApplication` is defined in the same file. |

```json
{
  "EntraApplication": {
    "Name": "Example application",
    "SecretLifetimeMonths": 12
  },
  "ExchangeOnlineAppPermissions": [
    {
      "UserPrincipalName": "example@domain.com",
      "Role": "Application Mail.Send"
    }
  ]
}
```

To scope an existing app, use `EntraAppName`:

```json
{
  "ExchangeOnlineAppPermissions": [
    {
      "EntraAppName": "Existing app name",
      "UserPrincipalName": "example@domain.com",
      "Role": "Application Mail.Send"
    }
  ]
}
```

The script resolves the UPN to the mailbox's primary SMTP address, creates a custom recipient scope for that mailbox, assigns the role to the Exchange Online service-principal reference, and runs `Test-ServicePrincipalAuthorization` for the target mailbox. Allow time for permission changes to propagate and rerun the authorization test if it initially reports the mailbox out of scope.

> [!IMPORTANT]
> Exchange Online Application RBAC grants are additive with Microsoft Entra application permissions. To limit `Mail.Send` to the scoped mailbox, remove any tenant-wide Microsoft Graph `Mail.Send` application permission from the app and revoke its existing admin consent before running this configuration. Keeping that Graph grant means the app can still send as other mailboxes. The script checks for an existing Graph `Mail.Send` app-role assignment and stops if it finds one. `ExchangeOnlinePermissions` is separate mailbox delegation (for example, `FullAccess`) and does not scope application `Mail.Send`.

To grant mailbox access to an app that already exists, use an `ExchangeOnlinePermissions` entry with its `EntraAppName` instead of defining `EntraApplication`. See [`permissions-emailrelay_addUPN.json`](permissions-emailrelay_addUPN.json) for the format.

```json
{
  "ExchangeOnlinePermissions": [
    {
      "EntraAppName": "Existing app name",
      "UserPrincipalName": "user@example.com",
      "AccessRights": "FullAccess"
    }
  ]
}
```

> [!NOTE]
> Resource names are resolved using the resource display name. Permission names are resolved against the resource's app roles; use permission GUIDs for delegated scopes or whenever name resolution is unavailable.

The sample files are applications specific.</ br>Use as samples to create own one.

| File | Example |
| --- | --- |
| [`permissions-emailrelay.json`](permissions-emailrelay.json) | Exchange Online `SMTP.SendAsApp` and mailbox access |
| [`permissions-gdi.json`](permissions-gdi.json) | Exchange Online scoped `Application Mail.Send` |
| [`permissions-intune-exports.json`](permissions-intune-exports.json) | Microsoft Graph application permissions |
| [`permissions-shopware_smtp.json`](permissions-shopware_smtp.json) | Exchange Online SMTP and mailbox access |
| [`permissions-swyxon.json`](permissions-swyxon.json) | Microsoft Graph permissions specified by ID |
| [`permissions-wpo365.json`](permissions-wpo365.json) | Microsoft Graph `Mail.Send` and mailbox access |
| [`permissions-gdi_addUPN.json`](permissions-gdi_addUPN.json) | Grant scoped `Application Mail.Send` to the existing GDI app |

## Look up resource and permission IDs

Look up a resource application ID by its display name:

```powershell
.\create-entra-app.ps1 -GetEntraResourceID "Office 365 Exchange Online"
```

Look up one or more app-role permission IDs by resource application ID. Separate multiple permission names with commas:

```powershell
.\create-entra-app.ps1 `
  -GetEntraPermissionID "SMTP.SendAsApp,POP.AccessAsApp" `
  -ResourceId "00000002-0000-0ff1-ce00-000000000000"
```

The `-GetEntraResourceID` and `-GetEntraPermissionID` options can be combined to resolve a permission using the resource display name:

```powershell
.\create-entra-app.ps1 `
  -GetEntraPermissionID "SMTP.SendAsApp,POP.AccessAsApp" `
  -GetEntraResourceID "Office 365 Exchange Online"
```

## Output and secret handling

The credentials JSON contains the tenant ID, client ID, app name, client secret, secret expiry, and OpenID Connect metadata URL. See [`_EXAMPLE-RESULT_auth_credentials.json`](_EXAMPLE-RESULT_auth_credentials.json) for its structure. When mailbox permissions are configured, the script adds the related Exchange Online UPNs if the credentials file already exists at the output path.

> [!WARNING]
> Treat the credentials file as a secret. Do not commit it, share it, or store it in an unprotected location. Restrict access, use an approved secrets manager for deployment, and rotate or revoke the client secret if it is exposed.

## Troubleshooting

### Device-code sign-in is blocked

If Conditional Access blocks device-code sign-in, the `-BrowserLogin` flow may fail with an access error. Use an organization-approved sign-in method or contact your Entra administrator; do not disable a Conditional Access policy without authorization.

### Exchange Online reports that a service principal was not found

An error such as the following has been observed during service-principal lookup:

```text
The operation couldn't be performed because the object 'GDI' couldn't be found on 'X.X.PROD.OUTLOOK.COM'.
```

The script looks up the Exchange Online service-principal reference by the Entra application's AppId. If no Exchange Online reference exists yet, it creates one using the Entra service principal's ObjectId. This avoids relying on the display name, which may not resolve consistently.

If the lookup or creation still fails, verify that the Entra application and service principal exist in the tenant used for Exchange Online, and that the signed-in account can manage Exchange Online service principals and mailbox permissions. The Entra application AppId and service principal ObjectId must belong to the same application and tenant.
