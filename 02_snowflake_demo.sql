-- =============================================================================
-- デモスクリプト: Snowflake側
-- 目的: BigLake Metastore上のIcebergテーブルをSnowflakeから操作する
-- 実行環境: Snowflake Worksheets / SnowSQL / Snowsight
-- アカウント: SFSEAPAC-K_FUKAMORI
-- =============================================================================

-- =============================================================================
-- 環境セットアップ
-- =============================================================================
USE ROLE ACCOUNTADMIN;
USE WAREHOUSE COMPUTE_WH;
USE DATABASE biglake_demo_db;
USE SCHEMA demo_ns;

-- =============================================================================
-- STEP 3: Snowflake側からBigLakeのIcebergテーブルが見れていることを確認する
-- =============================================================================

-- 3-1. Catalog-Linked Database内のスキーマ一覧
-- biglake_demo_db はBigLake Metastoreとリンクされたカタログリンクドデータベース
SHOW SCHEMAS IN DATABASE biglake_demo_db;

-- 3-2. demo_nsスキーマ内のIcebergテーブル一覧
SHOW ICEBERG TABLES IN SCHEMA biglake_demo_db.demo_ns;

-- 3-3. 各テーブルの行数を確認（BigQuery側と同じ結果になること）
SELECT 'REGION' AS table_name, COUNT(*) AS row_count FROM region
UNION ALL SELECT 'NATION', COUNT(*) FROM nation
UNION ALL SELECT 'SUPPLIER', COUNT(*) FROM supplier
UNION ALL SELECT 'CUSTOMER', COUNT(*) FROM customer
UNION ALL SELECT 'PART', COUNT(*) FROM part
UNION ALL SELECT 'PARTSUPP', COUNT(*) FROM partsupp
UNION ALL SELECT 'ORDERS', COUNT(*) FROM orders
UNION ALL SELECT 'LINEITEM', COUNT(*) FROM lineitem
ORDER BY row_count DESC;

-- 3-4. テーブル定義の確認（CUSTOMERテーブル）
DESC TABLE customer;

-- 3-5. Catalog Link の同期状態確認
SELECT SYSTEM$CATALOG_LINK_STATUS('biglake_demo_db');

-- =============================================================================
-- STEP 4: Snowflake側からテーブルにクエリできることを確認する
-- =============================================================================

-- 4-1. 単純なSELECT: CUSTOMER テーブル（15万行）
SELECT COUNT(*) AS total_customers FROM customer;

-- 4-2. フィルタ付きクエリ: 日本の顧客を取得（2テーブルJOIN）
SELECT
  c.c_custkey,
  c.c_name,
  c.c_acctbal,
  n.n_name AS nation
FROM customer c
JOIN nation n ON c.c_nationkey = n.n_nationkey
WHERE n.n_name = 'JAPAN'
ORDER BY c.c_acctbal DESC
LIMIT 10;

-- 4-3. 複雑なJOINクエリ: アジア地域の国別売上集計（5テーブルJOIN）
-- BigQuery側 STEP 2-3 と同じクエリ → 同じ結果が得られることを確認
SELECT
  n.n_name AS nation,
  COUNT(DISTINCT o.o_orderkey) AS total_orders,
  SUM(l.l_extendedprice * (1 - l.l_discount)) AS revenue
FROM lineitem l
JOIN orders o ON l.l_orderkey = o.o_orderkey
JOIN customer c ON o.o_custkey = c.c_custkey
JOIN nation n ON c.c_nationkey = n.n_nationkey
JOIN region r ON n.n_regionkey = r.r_regionkey
WHERE r.r_name = 'ASIA'
  AND o.o_orderdate BETWEEN '1994-01-01' AND '1994-12-31'
GROUP BY n.n_name
ORDER BY revenue DESC;

-- =============================================================================
-- STEP 5 (Snowflake側): パフォーマンス計測用クエリ
-- =============================================================================
-- ※ BigQuery側と同じクエリを実行し、実行時間を比較する
-- ※ 各クエリを2回実行し、2回目の時間で比較すること（キャッシュ考慮）

-- 5-1. パフォーマンス計測: TPC-H Q1相当（LINEITEMの集計、600万行フルスキャン）
SELECT
  l_returnflag,
  l_linestatus,
  SUM(l_quantity) AS sum_qty,
  SUM(l_extendedprice) AS sum_base_price,
  SUM(l_extendedprice * (1 - l_discount)) AS sum_disc_price,
  SUM(l_extendedprice * (1 - l_discount) * (1 + l_tax)) AS sum_charge,
  AVG(l_quantity) AS avg_qty,
  AVG(l_extendedprice) AS avg_price,
  AVG(l_discount) AS avg_disc,
  COUNT(*) AS count_order
FROM lineitem
WHERE l_shipdate <= DATEADD(DAY, -90, '1998-12-01')
GROUP BY l_returnflag, l_linestatus
ORDER BY l_returnflag, l_linestatus;
-- ★ 実行時間をメモ: _____ 秒

-- 5-2. パフォーマンス計測: 5テーブルJOIN（アジア地域売上集計）
SELECT
  n.n_name AS nation,
  SUM(l.l_extendedprice * (1 - l.l_discount)) AS revenue
FROM lineitem l
JOIN orders o ON l.l_orderkey = o.o_orderkey
JOIN customer c ON o.o_custkey = c.c_custkey
JOIN nation n ON c.c_nationkey = n.n_nationkey
JOIN region r ON n.n_regionkey = r.r_regionkey
WHERE r.r_name = 'ASIA'
  AND o.o_orderdate >= '1994-01-01'
  AND o.o_orderdate < '1995-01-01'
GROUP BY n.n_name
ORDER BY revenue DESC;
-- ★ 実行時間をメモ: _____ 秒

-- 5-3. パフォーマンス計測【重量級】: 顧客別売上ランキング + ウィンドウ関数
-- 全LINEITEM(600万行) × ORDERS × CUSTOMER をJOINし、顧客ごとの売上集計 +
-- 国別ランキング + 累積売上比率を計算する重いクエリ
SELECT
  nation,
  c_name,
  total_revenue,
  rank_in_nation,
  cumulative_revenue_pct
FROM (
  SELECT
    n.n_name AS nation,
    c.c_name,
    SUM(l.l_extendedprice * (1 - l.l_discount)) AS total_revenue,
    RANK() OVER (PARTITION BY n.n_name ORDER BY SUM(l.l_extendedprice * (1 - l.l_discount)) DESC) AS rank_in_nation,
    ROUND(SUM(SUM(l.l_extendedprice * (1 - l.l_discount))) OVER (PARTITION BY n.n_name ORDER BY SUM(l.l_extendedprice * (1 - l.l_discount)) DESC)
      / SUM(SUM(l.l_extendedprice * (1 - l.l_discount))) OVER (PARTITION BY n.n_name) * 100, 2) AS cumulative_revenue_pct
  FROM lineitem l
  JOIN orders o ON l.l_orderkey = o.o_orderkey
  JOIN customer c ON o.o_custkey = c.c_custkey
  JOIN nation n ON c.c_nationkey = n.n_nationkey
  GROUP BY n.n_name, c.c_name
)
WHERE rank_in_nation <= 3
ORDER BY nation, rank_in_nation;
-- ★ 実行時間をメモ: _____ 秒
-- このクエリは600万行のLINEITEMを全スキャンし、15万顧客×25カ国のウィンドウ関数を計算

-- 5-4. パフォーマンス計測【最重量級】: LINEITEM自己結合（同一注文内の品目ペア分析）
-- 同じ注文内の全品目ペアの相関を計算（大量のJOIN展開が発生）
SELECT
  l1.l_returnflag AS flag1,
  l2.l_returnflag AS flag2,
  COUNT(*) AS pair_count,
  AVG(l1.l_extendedprice + l2.l_extendedprice) AS avg_combined_price,
  SUM(l1.l_quantity * l2.l_quantity) AS cross_qty_product
FROM lineitem l1
JOIN lineitem l2
  ON l1.l_orderkey = l2.l_orderkey
  AND l1.l_linenumber < l2.l_linenumber
WHERE l1.l_shipdate BETWEEN '1995-01-01' AND '1995-03-31'
  AND l2.l_shipdate BETWEEN '1995-01-01' AND '1995-03-31'
GROUP BY l1.l_returnflag, l2.l_returnflag
ORDER BY pair_count DESC;
-- ★ 実行時間をメモ: _____ 秒
-- このクエリはLINEITEMの自己結合で大量のペアを生成し、計算負荷が非常に高い

-- 5-5. 直前のクエリのパフォーマンス詳細を確認
SELECT
  query_id,
  SUBSTR(query_text, 1, 60) AS query_preview,
  execution_time / 1000 AS execution_time_sec,
  bytes_scanned,
  rows_produced,
  partitions_scanned,
  partitions_total
FROM TABLE(INFORMATION_SCHEMA.QUERY_HISTORY_BY_SESSION())
WHERE query_type = 'SELECT'
ORDER BY start_time DESC
LIMIT 5;

-- =============================================================================
-- STEP 6: Snowflake側からテーブルのアップデートができることを確認する
-- =============================================================================
-- ★ ポイント: Snowflakeは Catalog-Linked Database 上の Iceberg テーブルに対して
--   INSERT / UPDATE / DELETE / MERGE が実行可能（フルDMLサポート）

-- 6-1. 更新前のデータを確認（日本の顧客TOP5）
SELECT
  c_custkey,
  c_name,
  c_comment
FROM customer
WHERE c_nationkey = (SELECT n_nationkey FROM nation WHERE n_name = 'JAPAN')
ORDER BY c_custkey
LIMIT 5;

-- 6-2. UPDATE: 日本の顧客のコメントに "[Updated by Snowflake]" を追加
-- このDMLはBigLake Metastore上のIcebergテーブルに直接書き込まれ、
-- BigQuery側からも即座に参照可能になる
UPDATE customer
SET c_comment = c_comment || ' [Updated by Snowflake]'
WHERE c_nationkey = (SELECT n_nationkey FROM nation WHERE n_name = 'JAPAN');

-- 6-3. 更新後のデータを確認
SELECT
  c_custkey,
  c_name,
  c_comment
FROM customer
WHERE c_nationkey = (SELECT n_nationkey FROM nation WHERE n_name = 'JAPAN')
ORDER BY c_custkey
LIMIT 5;
-- 期待結果: c_comment の末尾に " [Updated by Snowflake]" が追加されている

-- 6-4. 更新行数を確認
SELECT COUNT(*) AS updated_japan_customers
FROM customer
WHERE c_comment LIKE '%[Updated by Snowflake]%';
-- 期待結果: JAPAN の全顧客数

-- ★ この時点でBigQuery側の STEP 7 を実行して、更新が反映されていることを確認する

-- =============================================================================
-- STEP 7: 更新を元に戻す（Snowflake側から実行）
-- =============================================================================
-- ※ BigQuery側のSTEP 7で更新が見えることを確認した後、こちらを実行する
-- ※ BigQuery側はExternal Catalog TableのためDML非対応 → Snowflake側で元に戻す

-- 7-1. 元に戻す: "[Updated by Snowflake]" を除去
UPDATE customer
SET c_comment = REPLACE(c_comment, ' [Updated by Snowflake]', '')
WHERE c_comment LIKE '%[Updated by Snowflake]%';

-- 7-2. 元に戻ったことを確認（Snowflake側）
SELECT COUNT(*) AS still_updated
FROM customer
WHERE c_comment LIKE '%[Updated by Snowflake]%';
-- 期待結果: 0（全て元に戻った）

-- 7-3. データが元に戻ったことを確認
SELECT
  c_custkey,
  c_name,
  c_comment
FROM customer
WHERE c_nationkey = (SELECT n_nationkey FROM nation WHERE n_name = 'JAPAN')
ORDER BY c_custkey
LIMIT 5;
-- 期待結果: c_comment に "[Updated by Snowflake]" がなくなっている

-- ★ この後、BigQuery側でも元に戻ったことを確認（STEP 7-1を再実行 → 0件）

-- =============================================================================
-- 補足: デモで使用しているオブジェクト構成
-- =============================================================================
/*
┌─────────────────────────────────────────────────────────────────────────┐
│ アーキテクチャ概要                                                        │
├─────────────────────────────────────────────────────────────────────────┤
│                                                                         │
│  ┌──────────────┐    Iceberg REST API    ┌──────────────────────┐      │
│  │  Snowflake   │ ◄──────────────────────►│  BigLake Metastore   │      │
│  │              │    (Token Exchange)     │  (Iceberg Catalog)   │      │
│  │  CLD:        │                        │                      │      │
│  │  biglake_    │                        │  Catalog:            │      │
│  │  demo_db     │                        │  kfukamori_iceberg_  │      │
│  │              │                        │  buckets             │      │
│  └──────┬───────┘                        └──────────┬───────────┘      │
│         │                                           │                  │
│         │ External Vol (R/W)                        │ metadata         │
│         │                                           │                  │
│         ▼                                           ▼                  │
│  ┌──────────────────────────────────────────────────────────────┐      │
│  │               GCS Bucket: kfukamori_iceberg_buckets           │      │
│  │               (asia-northeast1)                               │      │
│  │                                                               │      │
│  │   Iceberg metadata (.json) + Parquet data files               │      │
│  └──────────────────────────────────────────┬───────────────────┘      │
│                                             │                          │
│                                             │ External Catalog Dataset │
│                                             ▼                          │
│                                  ┌──────────────────────┐              │
│                                  │    BigQuery           │              │
│                                  │    (SQL Engine)       │              │
│                                  │                       │              │
│                                  │    READ-ONLY access   │              │
│                                  │    via Iceberg        │              │
│                                  └──────────────────────┘              │
│                                                                         │
│  認証: Workload Identity Federation (OIDC Token Exchange)              │
│  プロジェクト: kfukamori-484004 (894016237950)                          │
│  リージョン: asia-northeast1                                            │
│                                                                         │
└─────────────────────────────────────────────────────────────────────────┘

テーブル一覧 (TPC-H SF1):
  - region     :         5行
  - nation     :        25行
  - supplier   :    10,000行
  - customer   :   150,000行
  - part       :   200,000行
  - partsupp   :   800,000行
  - orders     : 1,500,000行
  - lineitem   : 6,001,215行
  合計         : 8,661,245行

Snowflakeオブジェクト:
  - External Volume: biglake_demo_ext_vol (GCS: kfukamori_iceberg_buckets)
  - Catalog Integration: biglake_catalog_int (ICEBERG_REST → BigLake Metastore)
  - Database (CLD): biglake_demo_db (LINKED_CATALOG)
  - Schema: demo_ns
  - Tables: region, nation, supplier, customer, part, partsupp, orders, lineitem
*/
