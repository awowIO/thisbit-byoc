# Azure Blob / ADLS (`azure/`)

[![Deploy to Azure](https://aka.ms/deploytoazurebutton)](https://portal.azure.com/#create/Microsoft.Template/uri/https%3A%2F%2Fraw.githubusercontent.com%2FawowIO%2Fthisbit-byoc%2Fmain%2Fazure%2Fazuredeploy.json)

Once your Microsoft Entra tenant is connected in Thisbit, **Thisbit Connector** (`aedc1587-9429-480d-a3b3-03d0a34f0251`) is registered as an Enterprise Application in your tenant automatically.

## 1. Fastest: Deploy to Azure

1. Click **[Deploy to Azure ↗](https://portal.azure.com/#create/Microsoft.Template/uri/https%3A%2F%2Fraw.githubusercontent.com%2FawowIO%2Fthisbit-byoc%2Fmain%2Fazure%2Fazuredeploy.json)** and enter a storage account name.
2. Either paste your tenant's **Thisbit Connector** object ID (`az ad sp create --id aedc1587-9429-480d-a3b3-03d0a34f0251 --query id -o tsv`), or leave it blank and, after deployment, grant **Storage Blob Data Contributor** to **Thisbit Connector** in the **Access Control (IAM)** tab of each of the three containers, `studio-media`, `voice-reviews` and `published-docs`.
3. Paste the storage account name into **Thisbit → Integrations → Azure Blob** and click **Connect**.

## 2. Terraform (`main.tf`)

[`main.tf`](main.tf) resolves **Thisbit Connector** (`aedc1587-9429-480d-a3b3-03d0a34f0251`) in your tenant automatically:

```sh
az login --tenant <your-tenant-id>
export ARM_SUBSCRIPTION_ID="$(az account show --query id -o tsv)"

terraform init
terraform apply -var="storage_account_name=stthisbit01"
```

Deploying into a pre-vended landing-zone resource group (or a CI pipeline without Microsoft Graph permissions):

```sh
terraform apply \
  -var="storage_account_name=stthisbit01" \
  -var="resource_group_name=rg-existing" \
  -var="create_resource_group=false" \
  -var="thisbit_connector_object_id=<sp-object-id-in-your-tenant>"
```

## 3. Existing storage account

Create the three containers and grant the role on each of them. This leaves the account's retention settings as they are.

```sh
ACCOUNT=<storage-account>
ACCOUNT_ID="$(az storage account show --name "$ACCOUNT" --query id -o tsv)"
for CONTAINER in studio-media voice-reviews published-docs; do
  az storage container-rm create --storage-account "$ACCOUNT_ID" --name "$CONTAINER"
  az role assignment create \
    --assignee aedc1587-9429-480d-a3b3-03d0a34f0251 \
    --role "Storage Blob Data Contributor" \
    --scope "$ACCOUNT_ID/blobServices/default/containers/$CONTAINER"
done
```

## Access

The connector holds **Storage Blob Data Contributor** on `studio-media`, `voice-reviews` and `published-docs` (AWOW Docs), and nothing on the account or any other container. On those three it can read, write and delete blobs and delete the container itself. It cannot delete blob versions or change the retention settings.

An account deployed from an earlier template has the role on the whole account:

- **Terraform** replaces that assignment with the container assignments. Connector access can pause while the new ones take effect (a few minutes).
- **Bicep / ARM** adds the container assignments and leaves the old one. Once Thisbit connects, remove it:

```sh
ACCOUNT_ID="$(az storage account show --name <storage-account> --query id -o tsv)"
az role assignment delete \
  --assignee aedc1587-9429-480d-a3b3-03d0a34f0251 \
  --role "Storage Blob Data Contributor" \
  --scope "$ACCOUNT_ID"
```

## Retention

| Terraform | Bicep / ARM | Default | Effect |
| --- | --- | --- | --- |
| `enable_blob_soft_delete` | `enableBlobSoftDelete` | `true` | Deleted blobs, versions and containers can be restored for the retention period. |
| `enable_blob_versioning` | `enableBlobVersioning` | `true` | Overwrites and deletes keep a previous version. |
| `retention_days` | `retentionDays` | `7` | Azure's default for soft delete (1 to 365). |

- The lifecycle rule expires previous versions only, never the current blob. A document in `published-docs` stays, however old, until it is deleted or overwritten.
- **Deleting in Thisbit is no longer immediate erasure.** A version expires `retention_days` after it was written (lifecycle rules can take a day or two to run) and is then soft-deleted for `retention_days` more. With both settings on, plan for deleted data to remain recoverable, and billed, for up to about twice the retention period.
- With versioning on and soft delete off, an old blob's version can expire soon after the blob is deleted. Keep both on for a dependable recovery window.
- Redeploying with versioning on replaces the account's lifecycle policy, of which Azure allows one. Use an account dedicated to Thisbit.
- Versioning is not available on accounts with a hierarchical namespace (ADLS Gen2).
- None of this protects against deletion of the storage account itself.

## Recovery

Restoring access does not restore data, and restoring data does not restore access. They are two procedures. Both use:

```sh
ACCOUNT=<storage-account>
ACCOUNT_ID="$(az storage account show --name "$ACCOUNT" --query id -o tsv)"
```

### Credential recovery: the connector lost access, or may be compromised

Your tenant stores no Thisbit secret, so there is no key to rotate here: access is the container role assignments.

1. If you suspect compromise, remove access first, at every scope you granted:

   ```sh
   for SCOPE in "$ACCOUNT_ID" \
     "$ACCOUNT_ID/blobServices/default/containers/studio-media" \
     "$ACCOUNT_ID/blobServices/default/containers/voice-reviews" \
     "$ACCOUNT_ID/blobServices/default/containers/published-docs"; do
     az role assignment delete --assignee aedc1587-9429-480d-a3b3-03d0a34f0251 \
       --role "Storage Blob Data Contributor" --scope "$SCOPE"
   done
   ```

   Contact Thisbit, and do not redeploy until it is resolved: Terraform and Bicep recreate the assignments.
2. Look up the connector's current object ID with `az ad sp show --id aedc1587-9429-480d-a3b3-03d0a34f0251 --query id -o tsv`. If the enterprise application was deleted, `az ad sp create --id aedc1587-9429-480d-a3b3-03d0a34f0251` creates it with a **new** object ID.
3. Grant all three containers again by redeploying with that object ID or with the loop in section 3, then click **Connect** in Thisbit again.

### Data recovery: blobs or containers were deleted or overwritten

Run this as an operator of your own with **Storage Blob Data Contributor** on the account. If the connector caused the loss, do credential step 1 first. Recover within the retention period.

```sh
# A deleted container: find its version, then restore it
az storage container list --account-name "$ACCOUNT" --auth-mode login --include-deleted
az storage container restore --account-name "$ACCOUNT" --auth-mode login \
  --name <container> --deleted-version <version>

# A blob: list its versions and soft-deleted copies, then undelete those
az storage blob list --account-name "$ACCOUNT" --auth-mode login \
  --container-name <container> --prefix <blob> --include vd
az storage blob undelete --account-name "$ACCOUNT" --auth-mode login \
  --container-name <container> --name <blob>

# With versioning, make the wanted version current again
BLOB_URL="$(az storage blob url --account-name "$ACCOUNT" --auth-mode login \
  --container-name <container> --name <blob> -o tsv)"
az storage blob copy start --account-name "$ACCOUNT" --auth-mode login \
  --destination-container <container> --destination-blob <blob> \
  --source-uri "$BLOB_URL?versionid=<version-id>"
```

Check both `.thisbit-workspace` markers and `published-docs/.awow-docs-workspace` before reconnecting: they bind the account to your workspace.
