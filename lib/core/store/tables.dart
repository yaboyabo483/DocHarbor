/// 全部 DDL 集中在此，schema 变更只改这里 + 版本号。
const List<String> kSchemaStatements = [
  '''
  CREATE TABLE IF NOT EXISTS repos(
    id TEXT PRIMARY KEY,
    owner TEXT NOT NULL,
    name TEXT NOT NULL,
    url TEXT NOT NULL,
    ref TEXT NOT NULL DEFAULT '',
    tree_sha TEXT NOT NULL DEFAULT '',
    pushed_at TEXT,
    source_label TEXT,
    updated_at INTEGER NOT NULL DEFAULT 0
  )''',
  '''
  CREATE TABLE IF NOT EXISTS tree_snapshots(
    repo_id TEXT NOT NULL,
    ref TEXT NOT NULL,
    payload TEXT NOT NULL,
    entry_count INTEGER NOT NULL DEFAULT 0,
    source TEXT NOT NULL DEFAULT 'trees',
    complete INTEGER NOT NULL DEFAULT 1,
    fetched_at INTEGER NOT NULL DEFAULT 0,
    PRIMARY KEY(repo_id, ref)
  )''',
  '''
  CREATE TABLE IF NOT EXISTS docs(
    id TEXT NOT NULL,
    repo_id TEXT NOT NULL,
    path TEXT NOT NULL,
    title TEXT NOT NULL DEFAULT '',
    dir TEXT NOT NULL DEFAULT '',
    sha TEXT NOT NULL DEFAULT '',
    bytes INTEGER NOT NULL DEFAULT 0,
    quality TEXT NOT NULL DEFAULT 'ok',
    quality_score REAL NOT NULL DEFAULT 1,
    fetched_at INTEGER NOT NULL DEFAULT 0,
    etag TEXT,
    PRIMARY KEY(repo_id, id)
  )''',
  '''
  CREATE TABLE IF NOT EXISTS doc_bodies(
    doc_id TEXT NOT NULL,
    repo_id TEXT NOT NULL,
    sha TEXT NOT NULL DEFAULT '',
    markdown TEXT NOT NULL,
    bytes INTEGER NOT NULL DEFAULT 0,
    from_cache INTEGER NOT NULL DEFAULT 0,
    cached_at INTEGER NOT NULL DEFAULT 0,
    PRIMARY KEY(repo_id, doc_id)
  )''',
  '''
  CREATE TABLE IF NOT EXISTS edges(
    repo_id TEXT NOT NULL,
    from_id TEXT NOT NULL,
    to_id TEXT NOT NULL,
    anchor TEXT,
    text TEXT NOT NULL DEFAULT '',
    kind TEXT NOT NULL DEFAULT 'rel',
    raw TEXT,
    PRIMARY KEY(repo_id, from_id, to_id, kind)
  )''',
  '''
  CREATE TABLE IF NOT EXISTS attachments(
    repo_id TEXT NOT NULL,
    path TEXT NOT NULL,
    sha TEXT NOT NULL DEFAULT '',
    url TEXT,
    local_path TEXT,
    bytes INTEGER NOT NULL DEFAULT 0,
    missing INTEGER NOT NULL DEFAULT 0,
    PRIMARY KEY(repo_id, path)
  )''',
  '''
  CREATE TABLE IF NOT EXISTS speed_records(
    ip TEXT PRIMARY KEY,
    monitors TEXT NOT NULL DEFAULT '[]',
    tcp INTEGER NOT NULL DEFAULT 0,
    tls INTEGER NOT NULL DEFAULT 0,
    ttfb INTEGER NOT NULL DEFAULT 0,
    loss REAL NOT NULL DEFAULT 0,
    composite REAL NOT NULL DEFAULT 0,
    score REAL NOT NULL DEFAULT 0,
    chinaz INTEGER,
    measured_at INTEGER NOT NULL DEFAULT 0
  )''',
  '''
  CREATE TABLE IF NOT EXISTS speed_history(
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    recorded_at INTEGER NOT NULL,
    best_ip TEXT,
    best_composite REAL,
    payload TEXT NOT NULL DEFAULT '{}'
  )''',
  '''
  CREATE TABLE IF NOT EXISTS snap_jobs(
    id TEXT PRIMARY KEY,
    repo_id TEXT NOT NULL,
    scope TEXT NOT NULL DEFAULT 'current',
    target TEXT,
    state TEXT NOT NULL DEFAULT 'running',
    done INTEGER NOT NULL DEFAULT 0,
    total INTEGER NOT NULL DEFAULT 0,
    bytes INTEGER NOT NULL DEFAULT 0,
    bytes_total INTEGER NOT NULL DEFAULT 0,
    canceled INTEGER NOT NULL DEFAULT 0,
    error TEXT,
    created_at INTEGER NOT NULL DEFAULT 0
  )''',
  '''
  CREATE TABLE IF NOT EXISTS snap_entries(
    job_id TEXT NOT NULL,
    path TEXT NOT NULL,
    sha TEXT NOT NULL DEFAULT '',
    status TEXT NOT NULL DEFAULT 'pending',
    bytes INTEGER NOT NULL DEFAULT 0,
    sha256 TEXT,
    PRIMARY KEY(job_id, path)
  )''',
  '''
  CREATE TABLE IF NOT EXISTS reading_state(
    repo_id TEXT NOT NULL,
    doc_id TEXT NOT NULL,
    progress REAL NOT NULL DEFAULT 0,
    scroll_offset REAL NOT NULL DEFAULT 0,
    updated_at INTEGER NOT NULL DEFAULT 0,
    PRIMARY KEY(repo_id, doc_id)
  )''',
  '''
  CREATE TABLE IF NOT EXISTS favorites(
    repo_id TEXT NOT NULL,
    doc_id TEXT NOT NULL,
    created_at INTEGER NOT NULL DEFAULT 0,
    PRIMARY KEY(repo_id, doc_id)
  )''',
  '''
  CREATE TABLE IF NOT EXISTS notes(
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    repo_id TEXT NOT NULL,
    doc_id TEXT NOT NULL,
    body TEXT NOT NULL DEFAULT '',
    created_at INTEGER NOT NULL DEFAULT 0,
    updated_at INTEGER NOT NULL DEFAULT 0
  )''',
  '''
  CREATE TABLE IF NOT EXISTS sync_state(
    repo_id TEXT NOT NULL,
    ref TEXT NOT NULL,
    last_tree_sha TEXT NOT NULL DEFAULT '',
    last_sync_at INTEGER NOT NULL DEFAULT 0,
    status TEXT NOT NULL DEFAULT 'idle',
    detail TEXT,
    PRIMARY KEY(repo_id, ref)
  )''',
  '''
  CREATE TABLE IF NOT EXISTS meta(
    key TEXT PRIMARY KEY,
    value TEXT NOT NULL DEFAULT ''
  )''',
  'CREATE INDEX IF NOT EXISTS idx_docs_repo ON docs(repo_id)',
  'CREATE INDEX IF NOT EXISTS idx_edges_from ON edges(repo_id, from_id)',
  'CREATE INDEX IF NOT EXISTS idx_att_repo ON attachments(repo_id)',
];

/// FTS5 单独建：部分平台 sqlite 编译未带 FTS5，失败要能优雅降级到 LIKE。
const String kFtsCreate = '''
CREATE VIRTUAL TABLE IF NOT EXISTS docs_fts USING fts5(
  doc_id UNINDEXED,
  repo_id UNINDEXED,
  title,
  body,
  tokenize = 'unicode61 remove_diacritics 2'
)''';
