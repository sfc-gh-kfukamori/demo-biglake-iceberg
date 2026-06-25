#!/bin/bash
# =============================================================================
# BigQuery BigLake外部テーブルのメタデータを最新に更新するスクリプト
# 
# Snowflake側でDML（INSERT/UPDATE/DELETE）を実行した後、BigQuery側から
# 最新データを参照するためにこのスクリプトを実行する。
#
# 使い方:
#   ./refresh_bq_tables.sh [テーブル名]
#   ./refresh_bq_tables.sh          # 全テーブルを更新
#   ./refresh_bq_tables.sh customer # customerのみ更新
# =============================================================================

export PATH="/tmp/google-cloud-sdk/bin:$PATH"

PROJECT="kfukamori-484004"
PROJECT_NUMBER="894016237950"
CATALOG="kfukamori_iceberg_buckets"
NAMESPACE="demo_ns"
BUCKET="kfukamori_iceberg_buckets"
DATASET="demo_iceberg"
CONNECTION="${PROJECT}.asia-northeast1.biglake-conn"

TABLES=${1:-"customer lineitem nation orders part partsupp region supplier"}

ACCESS_TOKEN=$(gcloud auth print-access-token)

echo "=== BigQuery BigLake外部テーブル メタデータ更新 ==="
echo ""

for TABLE in $TABLES; do
  # BigLake Metastoreから最新のmetadata_locationを取得
  METADATA_LOCATION=$(curl -s \
    "https://biglake.googleapis.com/iceberg/v1/restcatalog/v1/projects/${PROJECT_NUMBER}/catalogs/${CATALOG}/namespaces/${NAMESPACE}/tables/${TABLE}" \
    -H "Authorization: Bearer $ACCESS_TOKEN" \
    -H "x-goog-user-project: ${PROJECT}" \
    | python3 -c "import json,sys; print(json.load(sys.stdin).get('metadata-location','ERROR'))")

  if [ "$METADATA_LOCATION" = "ERROR" ]; then
    echo "  [ERROR] ${TABLE}: BigLake Metastoreからメタデータ取得失敗"
    continue
  fi

  # CREATE OR REPLACE で最新メタデータに更新
  RESULT=$(bq query --use_legacy_sql=false --location=asia-northeast1 "
CREATE OR REPLACE EXTERNAL TABLE \`${PROJECT}\`.${DATASET}.${TABLE}
WITH CONNECTION \`${CONNECTION}\`
OPTIONS (
  format = 'ICEBERG',
  uris = ['${METADATA_LOCATION}']
);" 2>&1)

  if echo "$RESULT" | grep -q "Created"; then
    echo "  [OK] ${TABLE}: ${METADATA_LOCATION##*/}"
  elif echo "$RESULT" | grep -q "DONE"; then
    echo "  [OK] ${TABLE}: ${METADATA_LOCATION##*/}"
  else
    echo "  [??] ${TABLE}: ${RESULT}"
  fi
done

echo ""
echo "=== 更新完了 ==="
echo "BigQuery Console から最新データをクエリできます。"
echo "  SELECT * FROM \`${PROJECT}\`.${DATASET}.<table> LIMIT 10;"
