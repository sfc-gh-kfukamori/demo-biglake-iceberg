# Snowflake ↔ BigQuery Iceberg Interoperability Demo

GCS上のApache IcebergテーブルをBigLake Metastore（Iceberg REST Catalog）で管理し、SnowflakeとBigQueryの両方からアクセスするデモです。

## Architecture

```
┌───────────────────┐                           ┌─────────────────────────┐
│                   │     Iceberg REST API       │                         │
│    Snowflake      │◄─────────────────────────►│   BigLake Metastore     │
│                   │     (OIDC Token Exchange)  │   (Iceberg REST Catalog)│
│  Catalog-Linked   │                           │                         │
│  Database (CLD)   │                           │   Catalog:              │
│                   │                           │   kfukamori_iceberg_    │
│  Full READ/WRITE  │                           │   buckets               │
│  (DML supported)  │                           │                         │
└────────┬──────────┘                           └────────────┬────────────┘
         │                                                   │
         │ External Volume (R/W)                             │ metadata pointer
         │                                                   │
         ▼                                                   ▼
┌──────────────────────────────────────────────────────────────────────────┐
│                                                                          │
│              GCS Bucket: kfukamori_iceberg_buckets                        │
│              Region: asia-northeast1 (Tokyo)                              │
│                                                                          │
│              Apache Iceberg Format:                                       │
│              ├── metadata/ (.json manifest files)                         │
│              └── data/     (.parquet data files)                          │
│                                                                          │
└──────────────────────────────────┬───────────────────────────────────────┘
                                   │
                                   │ BigLake External Table
                                   ▼
                        ┌──────────────────────┐
                        │                      │
                        │     BigQuery         │
                        │                      │
                        │   READ-ONLY access   │
                        │   via BigLake conn   │
                        │                      │
                        └──────────────────────┘
```

## Key Technology Stack

| Component | Role |
|-----------|------|
| **Apache Iceberg** | Open table format (Parquet + metadata) |
| **BigLake Metastore** | Iceberg REST Catalog (central metadata management) |
| **GCS** | Object storage for data and metadata files |
| **Snowflake Catalog Integration** | ICEBERG_REST type, connects to BigLake Metastore |
| **Snowflake Catalog-Linked Database** | Auto-discovers tables from external catalog |
| **Snowflake External Volume** | R/W access to GCS bucket |
| **Workload Identity Federation** | OIDC Token Exchange for Snowflake → GCP auth |
| **BigQuery BigLake Connection** | Reads Iceberg data from GCS |

## Demo Flow (7 Steps)

```
STEP 1: [BigQuery]   Confirm Iceberg tables exist
STEP 2: [BigQuery]   Run queries (including 5-table JOINs)
STEP 3: [Snowflake]  Confirm same tables are visible
STEP 4: [Snowflake]  Run same queries from Snowflake
STEP 5: [Both]       Performance comparison (heavy queries)
STEP 6: [BQ→SF]      BEFORE check in BQ → UPDATE from Snowflake → AFTER check in BQ
STEP 7: [Snowflake]  Revert the update
```

### Execution Order

1. Run `01_bigquery_demo.sql` STEP 1, 2 in BigQuery Console
2. Run `02_snowflake_demo.sql` STEP 3, 4 in Snowflake Worksheets
3. Run STEP 5 on both sides simultaneously, compare execution times
4. Run `01_bigquery_demo.sql` STEP 6 (confirm no `[Updated by Snowflake]` exists)
5. Run `02_snowflake_demo.sql` STEP 6 (execute UPDATE)
6. Run `./refresh_bq_tables.sh customer` in terminal (refresh BQ metadata)
7. Run `01_bigquery_demo.sql` STEP 7 (confirm update is now visible in BQ)
8. Run `02_snowflake_demo.sql` STEP 7 (revert the update)

## File Structure

```
demo_biglake_iceberg/
├── README.md                 # This file
├── 00_README.sql             # Quick reference guide (SQL comments)
├── 01_bigquery_demo.sql      # BigQuery Console scripts (STEP 1,2,5,6,7)
├── 02_snowflake_demo.sql     # Snowflake Worksheets scripts (STEP 3,4,5,6,7)
├── refresh_bq_tables.sh      # Helper script to refresh BQ metadata after Snowflake DML
└── setup/
    └── 00_setup_snowflake.sql  # One-time setup: External Volume, Catalog Integration, CLD
```

## Dataset

**TPC-H Scale Factor 1** (benchmark dataset)

| Table | Rows | Description |
|-------|------|-------------|
| region | 5 | World regions |
| nation | 25 | Countries |
| supplier | 10,000 | Parts suppliers |
| customer | 150,000 | Customers |
| part | 200,000 | Parts catalog |
| partsupp | 800,000 | Part-supplier relationships |
| orders | 1,500,000 | Customer orders |
| lineitem | 6,001,215 | Order line items |
| **Total** | **8,661,245** | |

## Prerequisites

### GCP

- GCP Project: `kfukamori-484004` (Project Number: `894016237950`)
- GCS Bucket: `kfukamori_iceberg_buckets` (region: `asia-northeast1`)
- BigLake Metastore Catalog: `kfukamori_iceberg_buckets`
- BigLake Connection: `kfukamori-484004.asia-northeast1.biglake-conn`
- Workload Identity Pool: `snowflake-biglake-pool`
- OIDC Provider: `snowflake-oidc`
- `gcloud` CLI installed and authenticated

### Snowflake

- Account: `SFSEAPAC-K_FUKAMORI`
- Role: `ACCOUNTADMIN`
- Warehouse: `COMPUTE_WH`
- External Volume: `biglake_demo_ext_vol`
- Catalog Integration: `biglake_catalog_int`
- Database (CLD): `biglake_demo_db`
- Schema: `demo_ns`

## Setup (One-Time)

### 1. GCP: Workload Identity Federation

```bash
# Create Workload Identity Pool
gcloud iam workload-identity-pools create snowflake-biglake-pool \
  --location=global \
  --project=kfukamori-484004

# Create OIDC Provider
gcloud iam workload-identity-pools providers create-oidc snowflake-oidc \
  --location=global \
  --workload-identity-pool=snowflake-biglake-pool \
  --issuer-uri="https://identity.snowflake.com/oauth2/31303030/31303137/5a583438303136" \
  --allowed-audiences="https://iam.googleapis.com/projects/894016237950/locations/global/workloadIdentityPools/snowflake-biglake-pool/providers/snowflake-oidc" \
  --attribute-mapping="google.subject=assertion.sub" \
  --project=kfukamori-484004
```

### 2. GCP: IAM Grants to Snowflake WIF Subject

```bash
SUBJECT="principal://iam.googleapis.com/projects/894016237950/locations/global/workloadIdentityPools/snowflake-biglake-pool/subject/identity_catalog_integration_93E631EB27D9ECE01DE395CBEBD62B903652C5233943FFC290A3FCF8F2E65F6D"

# Service Usage Consumer (required for x-goog-user-project header)
gcloud projects add-iam-policy-binding kfukamori-484004 \
  --member="$SUBJECT" \
  --role="roles/serviceusage.serviceUsageConsumer"

# BigLake Admin (required for BigLake Metastore access)
gcloud projects add-iam-policy-binding kfukamori-484004 \
  --member="$SUBJECT" \
  --role="roles/biglake.admin"
```

### 3. GCP: GCS Bucket Permissions

```bash
# Snowflake External Volume service account needs bucket access
gsutil iam ch serviceAccount:k3y830000@awsapnortheast1-0987.iam.gserviceaccount.com:objectAdmin \
  gs://kfukamori_iceberg_buckets

gsutil iam ch serviceAccount:k3y830000@awsapnortheast1-0987.iam.gserviceaccount.com:legacyBucketReader \
  gs://kfukamori_iceberg_buckets
```

### 4. Snowflake: Create Objects

```sql
-- External Volume
CREATE OR REPLACE EXTERNAL VOLUME biglake_demo_ext_vol
  STORAGE_LOCATIONS = ((
    NAME = 'gcs-asia-ne1',
    STORAGE_PROVIDER = 'GCS',
    STORAGE_BASE_URL = 'gcs://kfukamori_iceberg_buckets/'
  ))
  ALLOW_WRITES = TRUE;

-- Catalog Integration (Iceberg REST → BigLake Metastore)
CREATE OR REPLACE CATALOG INTEGRATION biglake_catalog_int
  CATALOG_SOURCE = ICEBERG_REST
  TABLE_FORMAT = ICEBERG
  REST_CONFIG = (
    CATALOG_URI = 'https://biglake.googleapis.com/iceberg/v1/restcatalog'
    CATALOG_NAME = 'gs://kfukamori_iceberg_buckets'
    ADDITIONAL_HEADERS = ("x-goog-user-project" = 'kfukamori-484004')
  )
  REST_AUTHENTICATION = (
    TYPE = OAUTH
    OAUTH_GRANT_TYPE = TOKEN_EXCHANGE
    OAUTH_TOKEN_URI = 'https://sts.googleapis.com/v1/token'
    OAUTH_AUDIENCE = '//iam.googleapis.com/projects/894016237950/locations/global/workloadIdentityPools/snowflake-biglake-pool/providers/snowflake-oidc'
    OAUTH_ALLOWED_SCOPES = ('https://www.googleapis.com/auth/bigquery')
  )
  ENABLED = TRUE;

-- Catalog-Linked Database
CREATE OR REPLACE DATABASE biglake_demo_db
  LINKED_CATALOG = (CATALOG = 'biglake_catalog_int')
  EXTERNAL_VOLUME = 'biglake_demo_ext_vol';
```

### 5. BigQuery: Create BigLake Connection & External Tables

```bash
# Create BigLake connection
bq mk --connection --connection_type='CLOUD_RESOURCE' \
  --location=asia-northeast1 --project_id=kfukamori-484004 biglake-conn

# Grant GCS access to connection service account
gsutil iam ch serviceAccount:<CONNECTION_SA>:objectViewer gs://kfukamori_iceberg_buckets

# Create dataset and tables (use refresh_bq_tables.sh)
bq mk --dataset --location=asia-northeast1 kfukamori-484004:demo_iceberg
./refresh_bq_tables.sh
```

## Important Notes

- **BigQuery DML not supported**: BigQuery cannot run UPDATE/INSERT/DELETE on BigLake external tables. All DML must be executed from Snowflake.
- **Metadata refresh required**: After Snowflake DML, run `./refresh_bq_tables.sh` to update BigQuery table metadata to the latest Iceberg snapshot.
- **Performance comparison**: Run each query twice and use the second execution time to eliminate cold-start effects.
- **Authentication**: Snowflake authenticates to GCP via Workload Identity Federation (OIDC Token Exchange). No service account keys are stored in Snowflake.

## Troubleshooting

| Error | Cause | Fix |
|-------|-------|-----|
| `audience parameters is invalid` | OIDC provider missing allowed-audiences | Set `--allowed-audiences` on provider |
| `Forbidden: Caller does not have required permission to use project` | Missing serviceUsageConsumer | Grant `roles/serviceusage.serviceUsageConsumer` |
| `Forbidden: RPC error` | Missing BigLake access | Grant `roles/biglake.admin` |
| `Query needs to be retried to setup external volume` | Missing GCS bucket permission | Grant `roles/storage.legacyBucketReader` to External Volume SA |
| BigQuery shows stale data after Snowflake UPDATE | BQ metadata not refreshed | Run `./refresh_bq_tables.sh <table>` |
