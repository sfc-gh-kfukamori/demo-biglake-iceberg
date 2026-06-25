-- =============================================================================
-- Snowflake環境セットアップスクリプト（一度だけ実行）
-- =============================================================================
-- このスクリプトはデモ環境の初期構築に使用する。
-- 既に構築済みの場合は再実行不要。
-- =============================================================================

USE ROLE ACCOUNTADMIN;

-- =============================================================================
-- 1. External Volume (GCSバケットへのR/Wアクセス)
-- =============================================================================
CREATE OR REPLACE EXTERNAL VOLUME biglake_demo_ext_vol
  STORAGE_LOCATIONS = ((
    NAME = 'gcs-asia-ne1',
    STORAGE_PROVIDER = 'GCS',
    STORAGE_BASE_URL = 'gcs://kfukamori_iceberg_buckets/'
  ))
  ALLOW_WRITES = TRUE;

-- External VolumeのGCSサービスアカウントを確認
-- → このSAにGCSバケットの権限を付与する必要がある
DESC EXTERNAL VOLUME biglake_demo_ext_vol;

-- =============================================================================
-- 2. Catalog Integration (Iceberg REST → BigLake Metastore)
-- =============================================================================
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

-- Catalog Integrationの接続確認
-- → WORKLOAD_IDENTITY_FEDERATION_SUBJECT を確認し、IAM権限を付与する
DESC CATALOG INTEGRATION biglake_catalog_int;
SELECT SYSTEM$VERIFY_CATALOG_INTEGRATION('biglake_catalog_int');

-- =============================================================================
-- 3. Catalog-Linked Database
-- =============================================================================
CREATE OR REPLACE DATABASE biglake_demo_db
  LINKED_CATALOG = (CATALOG = 'biglake_catalog_int')
  EXTERNAL_VOLUME = 'biglake_demo_ext_vol';

-- =============================================================================
-- 4. TPC-Hデータのロード
-- =============================================================================
USE DATABASE biglake_demo_db;
USE SCHEMA demo_ns;

-- Namespace作成（初回のみ）
-- CREATE SCHEMA IF NOT EXISTS demo_ns;

-- TPC-H SF1 データをSNOWFLAKE_SAMPLE_DATAからコピー
CREATE ICEBERG TABLE IF NOT EXISTS region AS
  SELECT * FROM snowflake_sample_data.tpch_sf1.region;

CREATE ICEBERG TABLE IF NOT EXISTS nation AS
  SELECT * FROM snowflake_sample_data.tpch_sf1.nation;

CREATE ICEBERG TABLE IF NOT EXISTS supplier AS
  SELECT * FROM snowflake_sample_data.tpch_sf1.supplier;

CREATE ICEBERG TABLE IF NOT EXISTS customer AS
  SELECT * FROM snowflake_sample_data.tpch_sf1.customer;

CREATE ICEBERG TABLE IF NOT EXISTS part AS
  SELECT * FROM snowflake_sample_data.tpch_sf1.part;

CREATE ICEBERG TABLE IF NOT EXISTS partsupp AS
  SELECT * FROM snowflake_sample_data.tpch_sf1.partsupp;

CREATE ICEBERG TABLE IF NOT EXISTS orders AS
  SELECT * FROM snowflake_sample_data.tpch_sf1.orders;

CREATE ICEBERG TABLE IF NOT EXISTS lineitem AS
  SELECT * FROM snowflake_sample_data.tpch_sf1.lineitem;

-- データ確認
SELECT 'region' AS tbl, COUNT(*) AS cnt FROM region
UNION ALL SELECT 'nation', COUNT(*) FROM nation
UNION ALL SELECT 'supplier', COUNT(*) FROM supplier
UNION ALL SELECT 'customer', COUNT(*) FROM customer
UNION ALL SELECT 'part', COUNT(*) FROM part
UNION ALL SELECT 'partsupp', COUNT(*) FROM partsupp
UNION ALL SELECT 'orders', COUNT(*) FROM orders
UNION ALL SELECT 'lineitem', COUNT(*) FROM lineitem
ORDER BY cnt DESC;
