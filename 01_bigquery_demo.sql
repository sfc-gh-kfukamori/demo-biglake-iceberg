-- =============================================================================
-- デモスクリプト: BigQuery側
-- 目的: BigLake Metastore上のIcebergテーブルをBigQueryから操作する
-- 実行環境: BigQuery Console（https://console.cloud.google.com/bigquery）
-- プロジェクト: kfukamori-484004
-- リージョン: asia-northeast1 (東京)
-- データセット: demo_iceberg（BigLake外部テーブル方式）
-- =============================================================================

-- =============================================================================
-- STEP 1: BigQuery側にIcebergテーブルがあることを確認する
-- =============================================================================
-- GCS上のIcebergテーブルをBigLake Connection経由で参照している
-- Connection: kfukamori-484004.asia-northeast1.biglake-conn

-- 1-1. データセット内の全テーブル一覧
SELECT
  table_catalog,
  table_schema,
  table_name,
  table_type,
  creation_time
FROM `kfukamori-484004`.demo_iceberg.INFORMATION_SCHEMA.TABLES
ORDER BY table_name;
-- 期待結果: 8テーブル（customer, lineitem, nation, orders, part, partsupp, region, supplier）
-- table_type: EXTERNAL（GCS上のIcebergデータをBigLake経由で参照）

-- 1-2. 各テーブルの行数を確認
SELECT 'customer' AS table_name, COUNT(*) AS row_count FROM `kfukamori-484004`.demo_iceberg.customer
UNION ALL SELECT 'lineitem', COUNT(*) FROM `kfukamori-484004`.demo_iceberg.lineitem
UNION ALL SELECT 'nation', COUNT(*) FROM `kfukamori-484004`.demo_iceberg.nation
UNION ALL SELECT 'orders', COUNT(*) FROM `kfukamori-484004`.demo_iceberg.orders
UNION ALL SELECT 'part', COUNT(*) FROM `kfukamori-484004`.demo_iceberg.part
UNION ALL SELECT 'partsupp', COUNT(*) FROM `kfukamori-484004`.demo_iceberg.partsupp
UNION ALL SELECT 'region', COUNT(*) FROM `kfukamori-484004`.demo_iceberg.region
UNION ALL SELECT 'supplier', COUNT(*) FROM `kfukamori-484004`.demo_iceberg.supplier
ORDER BY row_count DESC;
-- 期待結果: TPC-H SF1 合計 約860万行
--   lineitem: 6,001,215 / orders: 1,500,000 / partsupp: 800,000
--   part: 200,000 / customer: 150,000 / supplier: 10,000
--   nation: 25 / region: 5

-- =============================================================================
-- STEP 2: BigQuery側からテーブルにクエリができることを確認する
-- =============================================================================

-- 2-1. 単純なSELECT: CUSTOMER テーブル（15万行）
SELECT COUNT(*) AS total_customers
FROM `kfukamori-484004`.demo_iceberg.customer;

-- 2-2. フィルタ付きクエリ: 日本の顧客を取得（2テーブルJOIN）
SELECT
  c.c_custkey,
  c.c_name,
  c.c_acctbal,
  n.n_name AS nation
FROM `kfukamori-484004`.demo_iceberg.customer c
JOIN `kfukamori-484004`.demo_iceberg.nation n
  ON c.c_nationkey = n.n_nationkey
WHERE n.n_name = 'JAPAN'
ORDER BY c.c_acctbal DESC
LIMIT 10;

-- 2-3. 複雑なJOINクエリ: アジア地域の国別売上集計（5テーブルJOIN）
-- LINEITEM → ORDERS → CUSTOMER → NATION → REGION
SELECT
  n.n_name AS nation,
  COUNT(DISTINCT o.o_orderkey) AS total_orders,
  SUM(l.l_extendedprice * (1 - l.l_discount)) AS revenue
FROM `kfukamori-484004`.demo_iceberg.lineitem l
JOIN `kfukamori-484004`.demo_iceberg.orders o
  ON l.l_orderkey = o.o_orderkey
JOIN `kfukamori-484004`.demo_iceberg.customer c
  ON o.o_custkey = c.c_custkey
JOIN `kfukamori-484004`.demo_iceberg.nation n
  ON c.c_nationkey = n.n_nationkey
JOIN `kfukamori-484004`.demo_iceberg.region r
  ON n.n_regionkey = r.r_regionkey
WHERE r.r_name = 'ASIA'
  AND o.o_orderdate BETWEEN '1994-01-01' AND '1994-12-31'
GROUP BY n.n_name
ORDER BY revenue DESC;

-- =============================================================================
-- STEP 5 (BigQuery側): パフォーマンス計測用クエリ
-- =============================================================================
-- ※ Snowflake側と同じクエリを実行し、実行時間を比較する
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
FROM `kfukamori-484004`.demo_iceberg.lineitem
WHERE l_shipdate <= DATE '1998-12-01' - INTERVAL 90 DAY
GROUP BY l_returnflag, l_linestatus
ORDER BY l_returnflag, l_linestatus;
-- ★ 実行時間をメモ: _____ 秒

-- 5-2. パフォーマンス計測: 5テーブルJOIN（アジア地域売上集計）
SELECT
  n.n_name AS nation,
  SUM(l.l_extendedprice * (1 - l.l_discount)) AS revenue
FROM `kfukamori-484004`.demo_iceberg.lineitem l
JOIN `kfukamori-484004`.demo_iceberg.orders o
  ON l.l_orderkey = o.o_orderkey
JOIN `kfukamori-484004`.demo_iceberg.customer c
  ON o.o_custkey = c.c_custkey
JOIN `kfukamori-484004`.demo_iceberg.nation n
  ON c.c_nationkey = n.n_nationkey
JOIN `kfukamori-484004`.demo_iceberg.region r
  ON n.n_regionkey = r.r_regionkey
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
  FROM `kfukamori-484004`.demo_iceberg.lineitem l
  JOIN `kfukamori-484004`.demo_iceberg.orders o ON l.l_orderkey = o.o_orderkey
  JOIN `kfukamori-484004`.demo_iceberg.customer c ON o.o_custkey = c.c_custkey
  JOIN `kfukamori-484004`.demo_iceberg.nation n ON c.c_nationkey = n.n_nationkey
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
FROM `kfukamori-484004`.demo_iceberg.lineitem l1
JOIN `kfukamori-484004`.demo_iceberg.lineitem l2
  ON l1.l_orderkey = l2.l_orderkey
  AND l1.l_linenumber < l2.l_linenumber
WHERE l1.l_shipdate BETWEEN '1995-01-01' AND '1995-03-31'
  AND l2.l_shipdate BETWEEN '1995-01-01' AND '1995-03-31'
GROUP BY l1.l_returnflag, l2.l_returnflag
ORDER BY pair_count DESC;
-- ★ 実行時間をメモ: _____ 秒
-- このクエリはLINEITEMの自己結合で大量のペアを生成し、計算負荷が非常に高い

-- =============================================================================
-- STEP 6 (BigQuery側): UPDATE前の状態を確認する（BEFORE）
-- ※ Snowflake側の STEP 6 を実行する「前に」このセクションを実行すること
-- =============================================================================

-- 6-1. BEFORE: 日本の顧客のコメントに "[Updated by Snowflake]" がないことを確認
SELECT
  c_custkey,
  c_name,
  c_comment
FROM `kfukamori-484004`.demo_iceberg.customer
WHERE c_nationkey = (
  SELECT n_nationkey FROM `kfukamori-484004`.demo_iceberg.nation WHERE n_name = 'JAPAN'
)
ORDER BY c_custkey
LIMIT 5;
-- 期待結果: c_comment には "[Updated by Snowflake]" が含まれていない（通常のコメントのみ）

-- 6-2. BEFORE: "[Updated by Snowflake]" を含む行は0件であることを確認
SELECT COUNT(*) AS updated_by_snowflake
FROM `kfukamori-484004`.demo_iceberg.customer
WHERE c_comment LIKE '%[Updated by Snowflake]%';
-- 期待結果: 0

-- ★★★ ここでSnowflake側のSTEP 6（UPDATE）を実行する ★★★
-- ★★★ その後ターミナルで refresh_bq_tables.sh customer を実行する ★★★

-- =============================================================================
-- STEP 7 (BigQuery側): Snowflakeの更新がBigQuery側からも見えることを確認する
-- ※ Snowflake側の STEP 6 実行後 + refresh_bq_tables.sh 実行後に実行すること
-- =============================================================================

-- 7-1. AFTER: Snowflakeで更新されたデータがBigQuery側から見える！
SELECT
  c_custkey,
  c_name,
  c_comment
FROM `kfukamori-484004`.demo_iceberg.customer
WHERE c_nationkey = (
  SELECT n_nationkey FROM `kfukamori-484004`.demo_iceberg.nation WHERE n_name = 'JAPAN'
)
ORDER BY c_custkey
LIMIT 5;
-- 期待結果: c_comment の末尾に " [Updated by Snowflake]" が追加されている！
-- → SnowflakeからのWRITEがBigQuery側からも確認できた！

-- 7-2. AFTER: 更新された行の件数を確認
SELECT COUNT(*) AS updated_by_snowflake
FROM `kfukamori-484004`.demo_iceberg.customer
WHERE c_comment LIKE '%[Updated by Snowflake]%';
-- 期待結果: 約5,948件（JAPANの全顧客）
-- → STEP 6-2では0件だったものが、Snowflakeからの更新で反映された！

-- ============================================================================
-- ※ NOTE: BigQuery側からのDML（UPDATE/INSERT/DELETE）はBigLake外部テーブルでは
--   サポートされていません。データの変更はSnowflake側から実行します。
--   → Snowflake側の STEP 7 で元に戻した後、再度 refresh_bq_tables.sh を実行し
--     こちらの STEP 6-2 を再実行すると 0件に戻ったことが確認できます。
-- ============================================================================
