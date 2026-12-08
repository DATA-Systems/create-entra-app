# Create Microsoft Entra apps

A PowerShell script for creating Microsoft Entra app registrations, assigning configured API permissions, granting consent for application permissions, and optionally configuring Exchange Online mailbox access or scoped application permissions.

The script writes app details and, when configured, client-secret details to a JSON credentials file. It can also look up resource and permission IDs by name.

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
| `SecretLifetimeMonths` | Optional client-secret lifetime in months. Omit this property or set it to `0` to skip creating a client secret. |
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

Client secrets are created only when `SecretLifetimeMonths` is greater than `0`. If the property is omitted or set to `0`, the app registration is created without a client secret, and the credentials JSON omits `AuthType`, `ClientSecret`, and `SecretExpires`.

For Exchange Online mailbox access, add an `ExchangeOnlinePermissions` array. The app created in the same file is used for these entries:

| Property | Purpose |
| --- | --- |
| `UserPrincipalName` | Mailbox UPN to grant access to. |
| `AccessRights` | Exchange mailbox access right to grant, such as `FullAccess`. |
| `EntraAppName` | Existing app's display name. Include this when granting mailbox access to an app defined outside this permission file; omit it when `EntraApplication` is defined in the same file. |

```json
{
  "ExchangeOnlinePermissions": [
    {
      "UserPrincipalName": "user@example.com",
      "AccessRights": "FullAccess"
    }
  ]
}
```

For mailbox-scoped application access, use `ExchangeOnlineAppPermissions` instead.

| Property | Purpose |
| --- | --- |
| `UserPrincipalName` | Mailbox UPN to include in the scope. |
| `Role` | Exchange Online application role, such as `Application Mail.Send`. |
| `EntraAppName` | Existing app's display name. Include this when the app is defined outside this permission file; omit it when `EntraApplication` is defined in the same file. |

```json
{
  "ExchangeOnlineAppPermissions": [
    {
      "UserPrincipalName": "example@domain.com",
      "Role": "Application Mail.Send"
    }
  ]
}
```

The script resolves the UPN to the mailbox's primary SMTP address, creates a custom recipient scope for that mailbox, assigns the role to the Exchange Online service-principal reference, and runs `Test-ServicePrincipalAuthorization` for the target mailbox. Allow time for permission changes to propagate and rerun the authorization test if it initially reports the mailbox out of scope.

> [!IMPORTANT]
> Exchange Online Application RBAC grants are additive with Microsoft Entra application permissions. To limit `Mail.Send` to the scoped mailbox, remove any tenant-wide Microsoft Graph `Mail.Send` application permission from the app and revoke its existing admin consent before running this configuration. Keeping that Graph grant means the app can still send as other mailboxes. The script checks for an existing Graph `Mail.Send` app-role assignment and stops if it finds one. `ExchangeOnlinePermissions` is separate mailbox delegation (for example, `FullAccess`) and does not scope application `Mail.Send`.

To grant mailbox access to an app that already exists, use `EntraAppName`.

```json
{
  "ExchangeOnlinePermissions": [
    {
      "EntraAppName": "Existing app name",
      "UserPrincipalName": "user@example.com",
      "AccessRights": "FullAccess"
    }
  ]
```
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

The credentials JSON contains the tenant ID, client ID, app name, and OpenID Connect metadata URL. When a client secret is created, it also contains the secret, its expiry, and `AuthType`. See [`_EXAMPLE-RESULT_auth_credentials.json`](_EXAMPLE-RESULT_auth_credentials.json) for the secret-enabled structure. When mailbox permissions are configured, the script adds the related Exchange Online UPNs if the credentials file already exists at the output path.

> [!WARNING]
> Treat the credentials file as a secret. Do not commit it, share it, or store it in an unprotected location. Restrict access, use an approved secrets manager for deployment, and rotate or revoke the client secret if it is exposed.

## Troubleshooting

### Device-code sign-in is blocked

If Conditional Access blocks device-code sign-in, the `-BrowserLogin` flow may fail with an access error. Use an organization-approved sign-in method or contact your Entra administrator; do not disable a Conditional Access policy without authorization.

## License
Shall be used under [GPLv3](LICENSE).
