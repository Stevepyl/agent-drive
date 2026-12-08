CREATE TABLE IF NOT EXISTS file_nodes (
			node_id      VARCHAR(64) PRIMARY KEY,
			path         VARCHAR(4096) NOT NULL,
			path_hash    VARCHAR(64) NOT NULL DEFAULT '',
			parent_path  VARCHAR(4096) NOT NULL,
			parent_path_hash VARCHAR(64) NOT NULL DEFAULT '',
			name         VARCHAR(255) NOT NULL,
			is_directory BOOLEAN NOT NULL DEFAULT FALSE,
			file_id      VARCHAR(64),
			inode_id     VARCHAR(64),
			created_at   TIMESTAMPTZ NOT NULL DEFAULT NOW()
		);


CREATE UNIQUE INDEX IF NOT EXISTS idx_path ON file_nodes(path_hash);


CREATE INDEX IF NOT EXISTS idx_parent ON file_nodes(parent_path_hash, name);


CREATE INDEX IF NOT EXISTS idx_file_id ON file_nodes(file_id);


CREATE INDEX IF NOT EXISTS idx_inode_id ON file_nodes(inode_id);


CREATE TABLE IF NOT EXISTS inodes (
			inode_id     VARCHAR(64) PRIMARY KEY,
			size_bytes   BIGINT NOT NULL DEFAULT 0,
			revision     BIGINT NOT NULL DEFAULT 1,
			mode         INT NOT NULL DEFAULT 420,
			status       VARCHAR(32) NOT NULL DEFAULT 'PENDING',
			created_at   TIMESTAMPTZ NOT NULL DEFAULT NOW(),
			mtime        TIMESTAMPTZ NOT NULL DEFAULT NOW(),
			confirmed_at TIMESTAMPTZ,
			expires_at   TIMESTAMPTZ
		);


CREATE INDEX IF NOT EXISTS idx_inodes_status ON inodes(status, created_at);


CREATE TABLE IF NOT EXISTS contents (
			inode_id                   VARCHAR(64) PRIMARY KEY,
			storage_type               VARCHAR(32) NOT NULL,
			storage_ref                TEXT NOT NULL,
			storage_ref_hash           VARCHAR(64) NOT NULL DEFAULT '',
			storage_encryption_mode    VARCHAR(16) NOT NULL DEFAULT 'legacy',
			storage_encryption_key_id  VARCHAR(256) NOT NULL DEFAULT '',
			content_blob               BYTEA,
			content_type               VARCHAR(255),
			checksum_sha256            VARCHAR(128),
			source_id                  VARCHAR(255)
		);


CREATE INDEX IF NOT EXISTS idx_contents_storage_ref_hash ON contents(storage_ref_hash);


CREATE TABLE IF NOT EXISTS semantic (
			inode_id                           VARCHAR(64) PRIMARY KEY,
			content_text                       TEXT,
			description                        TEXT,
			embedding                          vector(1024),
			embedding_revision                 BIGINT,
			description_embedding              vector(1024),
			description_embedding_revision     BIGINT
		);


CREATE INDEX IF NOT EXISTS idx_semantic_cosine ON semantic USING hnsw (embedding vector_cosine_ops);


CREATE INDEX IF NOT EXISTS idx_semantic_desc_cosine ON semantic USING hnsw (description_embedding vector_cosine_ops);


CREATE INDEX IF NOT EXISTS idx_semantic_fts_content ON semantic USING gin (to_tsvector('simple', coalesce(content_text,'')));


CREATE INDEX IF NOT EXISTS idx_semantic_fts_description ON semantic USING gin (to_tsvector('simple', coalesce(description,'')));


CREATE TABLE IF NOT EXISTS file_tags (
			file_id   VARCHAR(64) NOT NULL,
			inode_id  VARCHAR(64),
			tag_key   VARCHAR(255) NOT NULL,
			tag_value VARCHAR(255) NOT NULL DEFAULT '',
			PRIMARY KEY (file_id, tag_key)
		);


CREATE INDEX IF NOT EXISTS idx_kv ON file_tags(tag_key, tag_value);


CREATE TABLE IF NOT EXISTS uploads (
			upload_id          VARCHAR(64) PRIMARY KEY,
			file_id            VARCHAR(64) NOT NULL,
			inode_id           VARCHAR(64),
			target_path        VARCHAR(4096) NOT NULL,
			target_path_hash   VARCHAR(64) NOT NULL DEFAULT '',
			s3_upload_id       VARCHAR(255) NOT NULL,
			s3_key             VARCHAR(2048) NOT NULL,
			total_size         BIGINT NOT NULL,
			part_size          BIGINT NOT NULL,
			parts_total        INT NOT NULL,
			expected_revision  BIGINT,
			status             VARCHAR(32) NOT NULL DEFAULT 'UPLOADING',
			fingerprint_sha256 VARCHAR(128),
			idempotency_key    VARCHAR(255),
			description        TEXT,
			storage_encryption_mode VARCHAR(16) NOT NULL DEFAULT 'none',
			storage_encryption_key_id VARCHAR(256) NOT NULL DEFAULT '',
			created_at         TIMESTAMPTZ NOT NULL DEFAULT NOW(),
			updated_at         TIMESTAMPTZ NOT NULL DEFAULT NOW(),
			expires_at         TIMESTAMPTZ NOT NULL,
			active_target_path_hash VARCHAR(64) GENERATED ALWAYS AS (CASE WHEN status = 'UPLOADING' THEN target_path_hash ELSE NULL END) STORED
		);


CREATE INDEX IF NOT EXISTS idx_upload_path ON uploads(target_path_hash, status);


CREATE UNIQUE INDEX IF NOT EXISTS idx_idempotency ON uploads(idempotency_key);


CREATE UNIQUE INDEX IF NOT EXISTS idx_uploads_active ON uploads(active_target_path_hash);


CREATE TABLE IF NOT EXISTS semantic_tasks (
			task_id           VARCHAR(64) PRIMARY KEY,
			task_type         VARCHAR(32) NOT NULL,
			resource_id       VARCHAR(64) NOT NULL,
			resource_version  BIGINT NOT NULL,
			status            VARCHAR(20) NOT NULL,
			attempt_count     INT NOT NULL DEFAULT 0,
			max_attempts      INT NOT NULL DEFAULT 5,
			receipt           VARCHAR(128),
			leased_at         TIMESTAMPTZ,
			lease_until       TIMESTAMPTZ,
			available_at      TIMESTAMPTZ NOT NULL DEFAULT NOW(),
			payload_json      JSONB,
			last_error        TEXT,
			created_at        TIMESTAMPTZ NOT NULL DEFAULT NOW(),
			updated_at        TIMESTAMPTZ NOT NULL DEFAULT NOW(),
			completed_at      TIMESTAMPTZ,
			UNIQUE (task_type, resource_id, resource_version)
		);


CREATE INDEX IF NOT EXISTS idx_task_claim ON semantic_tasks(status, available_at, lease_until, created_at);


CREATE INDEX IF NOT EXISTS idx_task_claim_type ON semantic_tasks(status, task_type, available_at, created_at, task_id);


CREATE TABLE IF NOT EXISTS file_gc_tasks (
			task_id       VARCHAR(64) PRIMARY KEY,
			file_id       VARCHAR(64) NOT NULL,
			inode_id      VARCHAR(64),
			storage_type  VARCHAR(32) NOT NULL,
			storage_ref   TEXT NOT NULL,
			size_bytes    BIGINT NOT NULL DEFAULT 0,
			content_type  VARCHAR(255),
			status        VARCHAR(20) NOT NULL,
			attempt_count INT NOT NULL DEFAULT 0,
			max_attempts  INT NOT NULL DEFAULT 0,
			receipt       VARCHAR(128),
			leased_at     TIMESTAMPTZ,
			lease_until   TIMESTAMPTZ,
			available_at  TIMESTAMPTZ NOT NULL DEFAULT NOW(),
			last_error    TEXT,
			created_at    TIMESTAMPTZ NOT NULL DEFAULT NOW(),
			updated_at    TIMESTAMPTZ NOT NULL DEFAULT NOW(),
			completed_at  TIMESTAMPTZ,
			UNIQUE (file_id),
			UNIQUE (inode_id)
		);


CREATE INDEX IF NOT EXISTS idx_file_gc_claim ON file_gc_tasks(status, available_at, lease_until, created_at);


CREATE TABLE IF NOT EXISTS llm_usage (
			id              BIGSERIAL PRIMARY KEY,
			task_type       VARCHAR(32) NOT NULL,
			task_id         VARCHAR(64) NOT NULL,
			cost_millicents BIGINT NOT NULL DEFAULT 0,
			raw_units       BIGINT NOT NULL DEFAULT 0,
			raw_unit_type   VARCHAR(16) NOT NULL,
			created_at      TIMESTAMPTZ NOT NULL DEFAULT NOW()
		);


CREATE INDEX IF NOT EXISTS idx_llm_usage_created ON llm_usage(created_at);


CREATE TABLE IF NOT EXISTS git_workspaces (
			workspace_id VARCHAR(64) PRIMARY KEY,
			root_path    VARCHAR(512) NOT NULL,
			repo_url     TEXT NOT NULL,
			remote_name  VARCHAR(128) NOT NULL DEFAULT 'origin',
			branch_name  VARCHAR(255) NOT NULL DEFAULT '',
			base_commit  VARCHAR(64) NOT NULL DEFAULT '',
			head_commit  VARCHAR(64) NOT NULL DEFAULT '',
			mode         VARCHAR(32) NOT NULL DEFAULT 'fast',
			workspace_kind VARCHAR(16) NOT NULL DEFAULT 'main',
			common_workspace_id VARCHAR(64) NOT NULL DEFAULT '',
			worktree_name VARCHAR(255) NOT NULL DEFAULT '',
			gitdir_rel VARCHAR(1024) NOT NULL DEFAULT '',
			status       VARCHAR(32) NOT NULL DEFAULT 'active',
			created_at   TIMESTAMPTZ NOT NULL DEFAULT NOW(),
			updated_at   TIMESTAMPTZ NOT NULL DEFAULT NOW()
		);


ALTER TABLE git_workspaces ADD COLUMN workspace_kind VARCHAR(16) NOT NULL DEFAULT 'main';


ALTER TABLE git_workspaces ADD COLUMN common_workspace_id VARCHAR(64) NOT NULL DEFAULT '';


ALTER TABLE git_workspaces ADD COLUMN worktree_name VARCHAR(255) NOT NULL DEFAULT '';


ALTER TABLE git_workspaces ADD COLUMN gitdir_rel VARCHAR(1024) NOT NULL DEFAULT '';


CREATE UNIQUE INDEX IF NOT EXISTS uk_git_workspaces_root ON git_workspaces(root_path);


CREATE INDEX IF NOT EXISTS idx_git_workspaces_status ON git_workspaces(status, updated_at);


CREATE INDEX IF NOT EXISTS idx_git_workspaces_common ON git_workspaces(common_workspace_id, status);


CREATE TABLE IF NOT EXISTS git_workspace_tree_nodes (
			workspace_id VARCHAR(64) NOT NULL,
			commit_sha   VARCHAR(64) NOT NULL,
			path         VARCHAR(1024) NOT NULL,
			path_hash    VARCHAR(64) NOT NULL,
			parent_path  VARCHAR(1024) NOT NULL DEFAULT '',
			parent_path_hash VARCHAR(64) NOT NULL DEFAULT '',
			name         VARCHAR(255) NOT NULL,
			kind         VARCHAR(16) NOT NULL,
			mode         VARCHAR(16) NOT NULL,
			object_sha   VARCHAR(64) NOT NULL DEFAULT '',
			size_bytes   BIGINT NOT NULL DEFAULT -1,
			created_at   TIMESTAMPTZ NOT NULL DEFAULT NOW(),
			PRIMARY KEY (workspace_id, commit_sha, path_hash)
		);


CREATE INDEX IF NOT EXISTS idx_git_tree_parent ON git_workspace_tree_nodes(workspace_id, commit_sha, parent_path_hash);


CREATE TABLE IF NOT EXISTS git_workspace_git_state (
			workspace_id      VARCHAR(64) PRIMARY KEY,
			checkpoint_commit VARCHAR(64) NOT NULL DEFAULT '',
			storage_type      VARCHAR(32) NOT NULL DEFAULT '',
			storage_ref       TEXT NOT NULL,
			storage_ref_hash  VARCHAR(64) NOT NULL DEFAULT '',
			checksum_sha256   VARCHAR(128) NOT NULL DEFAULT '',
			size_bytes        BIGINT NOT NULL DEFAULT 0,
			content_blob      BYTEA,
			created_at        TIMESTAMPTZ NOT NULL DEFAULT NOW(),
			updated_at        TIMESTAMPTZ NOT NULL DEFAULT NOW()
		);


CREATE INDEX IF NOT EXISTS idx_git_state_ref_hash ON git_workspace_git_state(storage_ref_hash);


CREATE TABLE IF NOT EXISTS git_workspace_object_packs (
			workspace_id    VARCHAR(64) NOT NULL,
			pack_id         VARCHAR(64) NOT NULL,
			checksum_sha256 VARCHAR(128) NOT NULL DEFAULT '',
			size_bytes      BIGINT NOT NULL DEFAULT 0,
			content_blob    BYTEA,
			created_at      TIMESTAMPTZ NOT NULL DEFAULT NOW(),
			PRIMARY KEY (workspace_id, pack_id)
		);


CREATE INDEX IF NOT EXISTS idx_git_object_packs_created ON git_workspace_object_packs(workspace_id, created_at);


CREATE TABLE IF NOT EXISTS git_workspace_overlay (
			workspace_id    VARCHAR(64) NOT NULL,
			path            VARCHAR(1024) NOT NULL,
			path_hash       VARCHAR(64) NOT NULL,
			op              VARCHAR(16) NOT NULL,
			kind            VARCHAR(16) NOT NULL DEFAULT 'file',
			mode            VARCHAR(16) NOT NULL DEFAULT '',
			storage_type    VARCHAR(32) NOT NULL DEFAULT '',
			storage_ref     TEXT NOT NULL,
			storage_ref_hash VARCHAR(64) NOT NULL DEFAULT '',
			checksum_sha256 VARCHAR(128) NOT NULL DEFAULT '',
			size_bytes      BIGINT NOT NULL DEFAULT 0,
			base_object_sha VARCHAR(64) NOT NULL DEFAULT '',
			content_blob    BYTEA,
			created_at      TIMESTAMPTZ NOT NULL DEFAULT NOW(),
			updated_at      TIMESTAMPTZ NOT NULL DEFAULT NOW(),
			PRIMARY KEY (workspace_id, path_hash)
		);


CREATE INDEX IF NOT EXISTS idx_git_overlay_op ON git_workspace_overlay(workspace_id, op);


CREATE TABLE IF NOT EXISTS fs_layers (
			layer_id        VARCHAR(64) PRIMARY KEY,
			base_root_path  VARCHAR(512) NOT NULL,
			name            VARCHAR(255) NOT NULL DEFAULT '',
			state           VARCHAR(32) NOT NULL DEFAULT 'active',
			durability_mode VARCHAR(32) NOT NULL DEFAULT 'restore-safe',
			actor_id        VARCHAR(255) NOT NULL DEFAULT '',
			durable_seq     BIGINT NOT NULL DEFAULT 0,
			parent_layer_id VARCHAR(64) NOT NULL DEFAULT '',
			origin_seq      BIGINT NOT NULL DEFAULT 0,
			origin_checkpoint_id VARCHAR(64) NOT NULL DEFAULT '',
			root_layer_id   VARCHAR(64) NOT NULL DEFAULT '',
			depth           INT NOT NULL DEFAULT 0,
			origin          VARCHAR(32) NOT NULL DEFAULT 'create',
			created_at      TIMESTAMPTZ NOT NULL DEFAULT NOW(),
			updated_at      TIMESTAMPTZ NOT NULL DEFAULT NOW(),
			sealed_at       TIMESTAMPTZ
		);


ALTER TABLE fs_layers ADD COLUMN IF NOT EXISTS parent_layer_id VARCHAR(64) NOT NULL DEFAULT '';


ALTER TABLE fs_layers ADD COLUMN IF NOT EXISTS origin_seq BIGINT NOT NULL DEFAULT 0;


ALTER TABLE fs_layers ADD COLUMN IF NOT EXISTS origin_checkpoint_id VARCHAR(64) NOT NULL DEFAULT '';


ALTER TABLE fs_layers ADD COLUMN IF NOT EXISTS root_layer_id VARCHAR(64) NOT NULL DEFAULT '';


ALTER TABLE fs_layers ADD COLUMN IF NOT EXISTS depth INT NOT NULL DEFAULT 0;


ALTER TABLE fs_layers ADD COLUMN IF NOT EXISTS origin VARCHAR(32) NOT NULL DEFAULT 'create';


UPDATE fs_layers SET root_layer_id = layer_id WHERE root_layer_id = '' OR root_layer_id IS NULL;


CREATE INDEX IF NOT EXISTS idx_fs_layers_state ON fs_layers(state, updated_at);


CREATE INDEX IF NOT EXISTS idx_fs_layers_base_root ON fs_layers(base_root_path);


CREATE INDEX IF NOT EXISTS idx_fs_layers_name ON fs_layers(name, updated_at);


CREATE INDEX IF NOT EXISTS idx_fs_layers_parent ON fs_layers(parent_layer_id, state);


CREATE INDEX IF NOT EXISTS idx_fs_layers_root ON fs_layers(root_layer_id);


CREATE TABLE IF NOT EXISTS fs_layer_tags (
			layer_id   VARCHAR(64) NOT NULL,
			tag_key    VARCHAR(255) NOT NULL,
			tag_value  VARCHAR(255) NOT NULL DEFAULT '',
			created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
			PRIMARY KEY (layer_id, tag_key)
		);


CREATE INDEX IF NOT EXISTS idx_fs_layer_tags_kv ON fs_layer_tags(tag_key, tag_value);


CREATE INDEX IF NOT EXISTS idx_fs_layer_tags_key ON fs_layer_tags(tag_key);


CREATE TABLE IF NOT EXISTS fs_layer_entries (
			layer_id         VARCHAR(64) NOT NULL,
			path             VARCHAR(1024) NOT NULL,
			path_hash        VARCHAR(64) NOT NULL,
			parent_path      VARCHAR(1024) NOT NULL,
			parent_path_hash VARCHAR(64) NOT NULL,
			name             VARCHAR(255) NOT NULL,
			op               VARCHAR(16) NOT NULL,
			kind             VARCHAR(16) NOT NULL DEFAULT 'file',
			base_inode_id    VARCHAR(64) NOT NULL DEFAULT '',
			base_revision    BIGINT NOT NULL DEFAULT 0,
			storage_type     VARCHAR(32) NOT NULL DEFAULT '',
			storage_ref      TEXT NOT NULL,
			storage_ref_hash VARCHAR(64) NOT NULL DEFAULT '',
			storage_encryption_mode   VARCHAR(32) NOT NULL DEFAULT 'none',
			storage_encryption_key_id VARCHAR(255) NOT NULL DEFAULT '',
			content_blob     BYTEA,
			content_type     VARCHAR(255),
			content_text     TEXT,
			checksum_sha256  VARCHAR(128) NOT NULL DEFAULT '',
			size_bytes       BIGINT NOT NULL DEFAULT 0,
			mode             INT NOT NULL DEFAULT 420,
			entry_seq        BIGINT NOT NULL DEFAULT 0,
			created_at       TIMESTAMPTZ NOT NULL DEFAULT NOW(),
			updated_at       TIMESTAMPTZ NOT NULL DEFAULT NOW(),
			PRIMARY KEY (layer_id, path_hash, entry_seq)
		);


CREATE INDEX IF NOT EXISTS idx_fs_layer_entries_parent ON fs_layer_entries(layer_id, parent_path_hash);


CREATE INDEX IF NOT EXISTS idx_fs_layer_entries_seq ON fs_layer_entries(layer_id, entry_seq);


CREATE INDEX IF NOT EXISTS idx_fs_layer_entries_op ON fs_layer_entries(layer_id, op);


CREATE INDEX IF NOT EXISTS idx_fs_layer_entries_storage_ref ON fs_layer_entries(storage_ref_hash, storage_ref);


CREATE TABLE IF NOT EXISTS fs_layer_events (
			event_id        VARCHAR(64) PRIMARY KEY,
			layer_id        VARCHAR(64) NOT NULL,
			seq             BIGINT NOT NULL,
			actor_id        VARCHAR(255) NOT NULL DEFAULT '',
			op              VARCHAR(32) NOT NULL,
			path            VARCHAR(1024) NOT NULL,
			before_json     JSONB,
			after_json      JSONB,
			idempotency_key VARCHAR(255) NOT NULL DEFAULT '',
			created_at      TIMESTAMPTZ NOT NULL DEFAULT NOW()
		);


CREATE UNIQUE INDEX IF NOT EXISTS uk_fs_layer_events_seq ON fs_layer_events(layer_id, seq);


CREATE INDEX IF NOT EXISTS idx_fs_layer_events_created ON fs_layer_events(layer_id, created_at);


CREATE TABLE IF NOT EXISTS fs_layer_checkpoints (
			checkpoint_id VARCHAR(64) PRIMARY KEY,
			layer_id      VARCHAR(64) NOT NULL,
			durable_seq   BIGINT NOT NULL DEFAULT 0,
			label         VARCHAR(255) NOT NULL DEFAULT '',
			created_at    TIMESTAMPTZ NOT NULL DEFAULT NOW()
		);


CREATE INDEX IF NOT EXISTS idx_fs_layer_checkpoints_layer ON fs_layer_checkpoints(layer_id, created_at);


CREATE TABLE IF NOT EXISTS journals (
			tenant_id      VARCHAR(64)  NOT NULL,
			journal_id     VARCHAR(64)  NOT NULL,
			kind           VARCHAR(64)  NOT NULL,
			title          VARCHAR(255),
			actor_type     VARCHAR(64),
			actor_id       VARCHAR(255),
			source         VARCHAR(64),
			meta           JSONB,
			retention      JSONB,
			next_seq       BIGINT       NOT NULL DEFAULT 1,
			genesis        JSONB        NOT NULL,
			create_hash    VARCHAR(128) NOT NULL,
			genesis_hash   VARCHAR(128) NOT NULL,
			head_hash      VARCHAR(128) NOT NULL,
			created_at     TIMESTAMPTZ  NOT NULL DEFAULT NOW(),
			updated_at     TIMESTAMPTZ  NOT NULL DEFAULT NOW(),
			closed_at      TIMESTAMPTZ,
			PRIMARY KEY (tenant_id, journal_id)
		);


CREATE INDEX IF NOT EXISTS idx_kind_created ON journals(tenant_id, kind, created_at, journal_id);


CREATE INDEX IF NOT EXISTS idx_actor_created ON journals(tenant_id, actor_type, actor_id, created_at, journal_id);


CREATE TABLE IF NOT EXISTS journal_labels (
			tenant_id    VARCHAR(64)  NOT NULL,
			label_key    VARCHAR(128) NOT NULL,
			label_hash   VARCHAR(128) NOT NULL,
			label_value  TEXT         NOT NULL,
			journal_id   VARCHAR(64)  NOT NULL,
			created_at   TIMESTAMPTZ  NOT NULL,
			source_seq   BIGINT,
			PRIMARY KEY (tenant_id, label_key, label_hash, created_at, journal_id),
			UNIQUE (tenant_id, journal_id, label_key, label_hash)
		);


CREATE INDEX IF NOT EXISTS idx_journal_labels_journal ON journal_labels(tenant_id, journal_id);


CREATE TABLE IF NOT EXISTS journal_append_requests (
			tenant_id        VARCHAR(64)  NOT NULL,
			journal_id       VARCHAR(64)  NOT NULL,
			append_id        VARCHAR(128) NOT NULL,
			request_hash     VARCHAR(128) NOT NULL,
			writer_type      VARCHAR(64)  NOT NULL,
			writer_id        VARCHAR(255) NOT NULL,
			effective_source VARCHAR(64)  NOT NULL,
			first_seq        BIGINT       NOT NULL,
			last_seq         BIGINT       NOT NULL,
			count            INT          NOT NULL,
			head_hash        VARCHAR(128) NOT NULL,
			created_at       TIMESTAMPTZ  NOT NULL DEFAULT NOW(),
			expires_at       TIMESTAMPTZ,
			PRIMARY KEY (tenant_id, journal_id, append_id)
		);


CREATE INDEX IF NOT EXISTS idx_journal_append_requests_created ON journal_append_requests(tenant_id, created_at);


CREATE INDEX IF NOT EXISTS idx_journal_append_requests_expires ON journal_append_requests(tenant_id, expires_at);


CREATE TABLE IF NOT EXISTS journal_entries (
			tenant_id        VARCHAR(64)  NOT NULL,
			journal_id       VARCHAR(64)  NOT NULL,
			seq              BIGINT       NOT NULL,
			entry_id         VARCHAR(64)  NOT NULL,
			type             VARCHAR(128) NOT NULL,
			schema_version   INT          NOT NULL DEFAULT 1,
			status           VARCHAR(64),
			occurred_at      TIMESTAMPTZ  NOT NULL,
			observed_at      TIMESTAMPTZ  NOT NULL DEFAULT NOW(),
			actor_type       VARCHAR(64),
			actor_id         VARCHAR(255),
			source           VARCHAR(64)  NOT NULL,
			parent_entry_id  VARCHAR(64),
			correlation_id   VARCHAR(128),
			subjects         JSONB,
			summary          JSONB,
			artifact_refs    JSONB,
			prev_hash        VARCHAR(128) NOT NULL,
			entry_hash       VARCHAR(128) NOT NULL,
			PRIMARY KEY (tenant_id, journal_id, seq),
			UNIQUE (tenant_id, entry_id)
		);


CREATE INDEX IF NOT EXISTS idx_type_observed ON journal_entries(tenant_id, type, observed_at, journal_id, seq);


CREATE INDEX IF NOT EXISTS idx_type_status_observed ON journal_entries(tenant_id, type, status, observed_at, journal_id, seq);


CREATE INDEX IF NOT EXISTS idx_status_observed ON journal_entries(tenant_id, status, observed_at, journal_id, seq);


CREATE INDEX IF NOT EXISTS idx_actor_observed ON journal_entries(tenant_id, actor_type, actor_id, observed_at, journal_id, seq);


CREATE INDEX IF NOT EXISTS idx_parent_observed ON journal_entries(tenant_id, parent_entry_id, observed_at, journal_id, seq);


CREATE INDEX IF NOT EXISTS idx_correlation_observed ON journal_entries(tenant_id, correlation_id, observed_at, journal_id, seq);


CREATE TABLE IF NOT EXISTS journal_entry_subjects (
			tenant_id      VARCHAR(64)  NOT NULL,
			subject_type   VARCHAR(64)  NOT NULL,
			subject_hash   VARCHAR(128) NOT NULL,
			subject_id     TEXT         NOT NULL,
			occurred_at    TIMESTAMPTZ  NOT NULL,
			observed_at    TIMESTAMPTZ  NOT NULL,
			journal_id     VARCHAR(64)  NOT NULL,
			seq            BIGINT       NOT NULL,
			entry_id       VARCHAR(64)  NOT NULL,
			PRIMARY KEY (tenant_id, subject_type, subject_hash, observed_at, journal_id, seq)
		);


CREATE INDEX IF NOT EXISTS idx_journal_entry_subjects_entry ON journal_entry_subjects(tenant_id, entry_id);


CREATE INDEX IF NOT EXISTS idx_journal_entry_subjects_journal_seq ON journal_entry_subjects(tenant_id, journal_id, seq);


ALTER TABLE file_nodes ADD COLUMN IF NOT EXISTS content_layout VARCHAR(32) NOT NULL DEFAULT '';


ALTER TABLE file_nodes ADD COLUMN IF NOT EXISTS extent_ino BIGINT NULL;


CREATE INDEX IF NOT EXISTS idx_file_nodes_extent_ino ON file_nodes(extent_ino);


ALTER TABLE contents ADD COLUMN IF NOT EXISTS content_layout VARCHAR(32) NOT NULL DEFAULT '';


CREATE TABLE IF NOT EXISTS jfs_setting (
			name  VARCHAR(255) NOT NULL PRIMARY KEY,
			value TEXT NOT NULL
		);


CREATE TABLE IF NOT EXISTS jfs_counter (
			name  VARCHAR(255) NOT NULL PRIMARY KEY,
			value BIGINT NOT NULL
		);


CREATE TABLE IF NOT EXISTS jfs_node (
			inode          BIGINT NOT NULL PRIMARY KEY,
			type           SMALLINT NOT NULL,
			flags          SMALLINT NOT NULL DEFAULT 0,
			mode           SMALLINT NOT NULL,
			uid            INT NOT NULL DEFAULT 0,
			gid            INT NOT NULL DEFAULT 0,
			atime          BIGINT NOT NULL,
			mtime          BIGINT NOT NULL,
			ctime          BIGINT NOT NULL,
			atimensec      SMALLINT NOT NULL DEFAULT 0,
			mtimensec      SMALLINT NOT NULL DEFAULT 0,
			ctimensec      SMALLINT NOT NULL DEFAULT 0,
			nlink          INT NOT NULL,
			length         BIGINT NOT NULL DEFAULT 0,
			rdev           INT NOT NULL DEFAULT 0,
			parent         BIGINT NOT NULL DEFAULT 0,
			access_acl_id  INT NOT NULL DEFAULT 0,
			default_acl_id INT NOT NULL DEFAULT 0,
			tier_id        SMALLINT NOT NULL DEFAULT 0
		);


CREATE TABLE IF NOT EXISTS jfs_edge (
			id     BIGSERIAL PRIMARY KEY,
			parent BIGINT NOT NULL,
			name   BYTEA NOT NULL,
			inode  BIGINT NOT NULL,
			type   SMALLINT NOT NULL,
			UNIQUE (parent, name)
		);


CREATE INDEX IF NOT EXISTS idx_jfs_edge_inode ON jfs_edge(inode);


CREATE TABLE IF NOT EXISTS jfs_symlink (
			inode  BIGINT NOT NULL PRIMARY KEY,
			target BYTEA NOT NULL
		);


CREATE TABLE IF NOT EXISTS jfs_chunk (
			id     BIGSERIAL PRIMARY KEY,
			inode  BIGINT NOT NULL,
			indx   INT NOT NULL,
			slices BYTEA NOT NULL,
			UNIQUE (inode, indx)
		);


CREATE TABLE IF NOT EXISTS jfs_chunk_ref (
			chunkid BIGINT NOT NULL PRIMARY KEY,
			size    INT NOT NULL,
			refs    INT NOT NULL
		);


CREATE INDEX IF NOT EXISTS idx_jfs_chunk_ref_refs ON jfs_chunk_ref(refs);


CREATE TABLE IF NOT EXISTS jfs_delslices (
			chunkid BIGINT NOT NULL PRIMARY KEY,
			deleted BIGINT NOT NULL,
			slices  BYTEA NOT NULL
		);


CREATE TABLE IF NOT EXISTS jfs_session2 (
			sid    BIGINT NOT NULL PRIMARY KEY,
			expire BIGINT NOT NULL,
			info   BYTEA NULL
		);


CREATE TABLE IF NOT EXISTS jfs_sustained (
			id    BIGSERIAL PRIMARY KEY,
			sid   BIGINT NOT NULL,
			inode BIGINT NOT NULL,
			UNIQUE (sid, inode)
		);


CREATE INDEX IF NOT EXISTS idx_jfs_sustained_inode ON jfs_sustained(inode);


CREATE TABLE IF NOT EXISTS jfs_delfile (
			inode  BIGINT NOT NULL PRIMARY KEY,
			length BIGINT NOT NULL,
			expire BIGINT NOT NULL
		);


CREATE TABLE IF NOT EXISTS jfs_flock (
			id    BIGSERIAL PRIMARY KEY,
			inode BIGINT NOT NULL,
			sid   BIGINT NOT NULL,
			owner BIGINT NOT NULL,
			ltype SMALLINT NOT NULL,
			UNIQUE (inode, sid, owner)
		);


CREATE TABLE IF NOT EXISTS jfs_plock (
			id      BIGSERIAL PRIMARY KEY,
			inode   BIGINT NOT NULL,
			sid     BIGINT NOT NULL,
			owner   BIGINT NOT NULL,
			records BYTEA NOT NULL,
			UNIQUE (inode, sid, owner)
		);


CREATE TABLE IF NOT EXISTS slice_compact_tasks (
			task_id       VARCHAR(64) PRIMARY KEY,
			extent_ino    BIGINT NOT NULL,
			chunk         INT NOT NULL,
			status        VARCHAR(20) NOT NULL,
			attempt_count INT NOT NULL DEFAULT 0,
			max_attempts  INT NOT NULL DEFAULT 0,
			receipt       VARCHAR(128),
			leased_at     TIMESTAMPTZ,
			lease_until   TIMESTAMPTZ,
			available_at  TIMESTAMPTZ NOT NULL DEFAULT NOW(),
			last_error    TEXT,
			created_at    TIMESTAMPTZ NOT NULL DEFAULT NOW(),
			updated_at    TIMESTAMPTZ NOT NULL DEFAULT NOW(),
			completed_at  TIMESTAMPTZ
		);


CREATE UNIQUE INDEX IF NOT EXISTS uk_slice_compact_ino_chunk ON slice_compact_tasks(extent_ino, chunk);


CREATE INDEX IF NOT EXISTS idx_slice_compact_claim ON slice_compact_tasks(status, available_at, lease_until, created_at);


CREATE TABLE IF NOT EXISTS block_gc_tasks (
			task_id       VARCHAR(64) PRIMARY KEY,
			block_key     VARCHAR(512) NOT NULL,
			extent_ino    BIGINT,
			size_bytes    BIGINT NOT NULL DEFAULT 0,
			status        VARCHAR(20) NOT NULL,
			attempt_count INT NOT NULL DEFAULT 0,
			max_attempts  INT NOT NULL DEFAULT 0,
			receipt       VARCHAR(128),
			leased_at     TIMESTAMPTZ,
			lease_until   TIMESTAMPTZ,
			available_at  TIMESTAMPTZ NOT NULL DEFAULT NOW(),
			last_error    TEXT,
			created_at    TIMESTAMPTZ NOT NULL DEFAULT NOW(),
			updated_at    TIMESTAMPTZ NOT NULL DEFAULT NOW(),
			completed_at  TIMESTAMPTZ
		);


CREATE UNIQUE INDEX IF NOT EXISTS uk_block_gc_block_key ON block_gc_tasks(block_key);


CREATE INDEX IF NOT EXISTS idx_block_gc_claim ON block_gc_tasks(status, available_at, lease_until, created_at);
