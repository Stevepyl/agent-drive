CREATE TABLE IF NOT EXISTS file_nodes (
			node_id      VARCHAR(64) PRIMARY KEY,
			path         TEXT NOT NULL,
			path_hash    VARCHAR(64) NOT NULL DEFAULT '',
			parent_path  TEXT NOT NULL,
			parent_path_hash VARCHAR(64) NOT NULL DEFAULT '',
			name         VARCHAR(255) NOT NULL,
			is_directory BOOLEAN NOT NULL DEFAULT FALSE,
			file_id      VARCHAR(64),
			inode_id     VARCHAR(64),
			created_at   DATETIME(3) NOT NULL DEFAULT CURRENT_TIMESTAMP(3)
		);


CREATE UNIQUE INDEX idx_path ON file_nodes(path_hash);


CREATE INDEX idx_parent ON file_nodes(parent_path_hash, name);


CREATE INDEX idx_file_id ON file_nodes(file_id);


CREATE INDEX idx_inode_id ON file_nodes(inode_id);


CREATE TABLE IF NOT EXISTS inodes (
			inode_id     VARCHAR(64) PRIMARY KEY,
			size_bytes   BIGINT NOT NULL DEFAULT 0,
			revision     BIGINT NOT NULL DEFAULT 1,
			mode         INT UNSIGNED NOT NULL DEFAULT 420,
			status       VARCHAR(32) NOT NULL DEFAULT 'PENDING',
			created_at   DATETIME(3) NOT NULL DEFAULT CURRENT_TIMESTAMP(3),
			mtime        DATETIME(3) NOT NULL DEFAULT CURRENT_TIMESTAMP(3),
			confirmed_at DATETIME(3),
			expires_at   DATETIME(3)
		);


CREATE INDEX idx_inodes_status ON inodes(status, created_at);


CREATE TABLE IF NOT EXISTS contents (
			inode_id                   VARCHAR(64) PRIMARY KEY,
			storage_type               VARCHAR(32) NOT NULL,
			storage_ref                TEXT NOT NULL,
			storage_ref_hash           VARCHAR(64) NOT NULL DEFAULT '',
			storage_encryption_mode    VARCHAR(16) NOT NULL DEFAULT 'legacy',
			storage_encryption_key_id  VARCHAR(256) NOT NULL DEFAULT '',
			content_blob               LONGBLOB,
			content_type               VARCHAR(255),
			checksum_sha256            VARCHAR(128),
			source_id                  VARCHAR(255)
		);


CREATE INDEX idx_contents_storage_ref_hash ON contents(storage_ref_hash);


CREATE TABLE IF NOT EXISTS semantic (
			inode_id                           VARCHAR(64) PRIMARY KEY,
			content_text                       LONGTEXT,
			description                        LONGTEXT,
			embedding                          VECTOR(1024) GENERATED ALWAYS AS (EMBED_TEXT(
				'tidbcloud_free/amazon/titan-embed-text-v2',
				content_text,
				'{"dimensions":1024}'
			)) STORED,
			embedding_revision                 BIGINT,
			description_embedding              VECTOR(1024) GENERATED ALWAYS AS (EMBED_TEXT(
				'tidbcloud_free/amazon/titan-embed-text-v2',
				description,
				'{"dimensions":1024}'
			)) STORED,
			description_embedding_revision     BIGINT,
			FULLTEXT INDEX idx_semantic_fts_content (content_text) WITH PARSER MULTILINGUAL,
			FULLTEXT INDEX idx_semantic_fts_description (description) WITH PARSER MULTILINGUAL
		);


ALTER TABLE semantic
			ADD VECTOR INDEX idx_semantic_cosine((VEC_COSINE_DISTANCE(embedding)))
			ADD_COLUMNAR_REPLICA_ON_DEMAND;


ALTER TABLE semantic
			ADD VECTOR INDEX idx_semantic_desc_cosine((VEC_COSINE_DISTANCE(description_embedding)))
			ADD_COLUMNAR_REPLICA_ON_DEMAND;


CREATE TABLE IF NOT EXISTS file_tags (
			file_id   VARCHAR(64) NOT NULL,
			inode_id  VARCHAR(64),
			tag_key   VARCHAR(255) NOT NULL,
			tag_value VARCHAR(255) NOT NULL DEFAULT '',
			PRIMARY KEY (file_id, tag_key)
		);


CREATE INDEX idx_kv ON file_tags(tag_key, tag_value);


CREATE TABLE IF NOT EXISTS uploads (
			upload_id          VARCHAR(64) PRIMARY KEY,
			file_id            VARCHAR(64) NOT NULL,
			inode_id           VARCHAR(64),
			target_path        TEXT NOT NULL,
			target_path_hash   VARCHAR(64) NOT NULL DEFAULT '',
			s3_upload_id       VARCHAR(255) NOT NULL,
			s3_key             VARCHAR(2048) NOT NULL,
			storage_encryption_mode VARCHAR(16) NOT NULL DEFAULT 'none',
			storage_encryption_key_id VARCHAR(256) NOT NULL DEFAULT '',
			total_size         BIGINT NOT NULL,
			part_size          BIGINT NOT NULL,
			parts_total        INT NOT NULL,
			expected_revision  BIGINT NULL,
			status             VARCHAR(32) NOT NULL DEFAULT 'UPLOADING',
			fingerprint_sha256 VARCHAR(128),
			idempotency_key    VARCHAR(255),
			description        LONGTEXT,
			created_at         DATETIME(3) NOT NULL DEFAULT CURRENT_TIMESTAMP(3),
			updated_at         DATETIME(3) NOT NULL DEFAULT CURRENT_TIMESTAMP(3) ON UPDATE CURRENT_TIMESTAMP(3),
			expires_at         DATETIME(3) NOT NULL,
			active_target_path_hash VARCHAR(64) AS (CASE WHEN status = 'UPLOADING' THEN target_path_hash ELSE NULL END) VIRTUAL
		);


ALTER TABLE uploads ADD COLUMN expected_revision BIGINT NULL;


CREATE INDEX idx_upload_path ON uploads(target_path_hash, status);


CREATE UNIQUE INDEX idx_idempotency ON uploads(idempotency_key);


CREATE UNIQUE INDEX idx_uploads_active ON uploads(active_target_path_hash);


CREATE TABLE IF NOT EXISTS semantic_tasks (
			task_id           VARCHAR(64) PRIMARY KEY,
			task_type         VARCHAR(32) NOT NULL,
			resource_id       VARCHAR(64) NOT NULL,
			resource_version  BIGINT NOT NULL,
			status            VARCHAR(20) NOT NULL,
			attempt_count     INT NOT NULL DEFAULT 0,
			max_attempts      INT NOT NULL DEFAULT 5,
			receipt           VARCHAR(128) NULL,
			leased_at         DATETIME(3) NULL,
			lease_until       DATETIME(3) NULL,
			available_at      DATETIME(3) NOT NULL DEFAULT CURRENT_TIMESTAMP(3),
			payload_json      JSON NULL,
			last_error        TEXT NULL,
			created_at        DATETIME(3) NOT NULL DEFAULT CURRENT_TIMESTAMP(3),
			updated_at        DATETIME(3) NOT NULL DEFAULT CURRENT_TIMESTAMP(3),
			completed_at      DATETIME(3) NULL
		);


CREATE UNIQUE INDEX uk_task_resource_version ON semantic_tasks(task_type, resource_id, resource_version);


CREATE INDEX idx_task_claim ON semantic_tasks(status, available_at, lease_until, created_at);


CREATE INDEX idx_task_claim_type ON semantic_tasks(status, task_type, available_at, created_at, task_id);


CREATE TABLE IF NOT EXISTS file_gc_tasks (
			task_id       VARCHAR(64) PRIMARY KEY,
			file_id       VARCHAR(64) NOT NULL,
			inode_id      VARCHAR(64),
			storage_type  VARCHAR(32) NOT NULL,
			storage_ref   TEXT NOT NULL,
			size_bytes    BIGINT NOT NULL DEFAULT 0,
			content_type  VARCHAR(255) NULL,
			status        VARCHAR(20) NOT NULL,
			attempt_count INT NOT NULL DEFAULT 0,
			max_attempts  INT NOT NULL DEFAULT 0,
			receipt       VARCHAR(128) NULL,
			leased_at     DATETIME(3) NULL,
			lease_until   DATETIME(3) NULL,
			available_at  DATETIME(3) NOT NULL DEFAULT CURRENT_TIMESTAMP(3),
			last_error    TEXT NULL,
			created_at    DATETIME(3) NOT NULL DEFAULT CURRENT_TIMESTAMP(3),
			updated_at    DATETIME(3) NOT NULL DEFAULT CURRENT_TIMESTAMP(3),
			completed_at  DATETIME(3) NULL
		);


CREATE UNIQUE INDEX uk_file_gc_file_id ON file_gc_tasks(file_id);


CREATE UNIQUE INDEX uk_file_gc_inode_id ON file_gc_tasks(inode_id);


CREATE INDEX idx_file_gc_claim ON file_gc_tasks(status, available_at, lease_until, created_at);


CREATE TABLE IF NOT EXISTS llm_usage (
			id              BIGINT AUTO_INCREMENT PRIMARY KEY,
			task_type       VARCHAR(32) NOT NULL,
			task_id         VARCHAR(64) NOT NULL,
			cost_millicents BIGINT NOT NULL DEFAULT 0,
			raw_units       BIGINT NOT NULL DEFAULT 0,
			raw_unit_type   VARCHAR(16) NOT NULL,
			created_at      DATETIME(3) NOT NULL DEFAULT CURRENT_TIMESTAMP(3)
		);


CREATE INDEX idx_llm_usage_created ON llm_usage(created_at);


CREATE TABLE IF NOT EXISTS fs_events (
			seq        BIGINT UNSIGNED AUTO_INCREMENT PRIMARY KEY,
			path       TEXT NOT NULL,
			op         VARCHAR(64) NOT NULL,
			actor      VARCHAR(255),
			ts         BIGINT NOT NULL,
			created_at DATETIME(3) NOT NULL DEFAULT CURRENT_TIMESTAMP(3)
		);


CREATE INDEX idx_fs_events_created ON fs_events(created_at);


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
			created_at   DATETIME(3) NOT NULL DEFAULT CURRENT_TIMESTAMP(3),
			updated_at   DATETIME(3) NOT NULL DEFAULT CURRENT_TIMESTAMP(3) ON UPDATE CURRENT_TIMESTAMP(3)
		);


ALTER TABLE git_workspaces ADD COLUMN workspace_kind VARCHAR(16) NOT NULL DEFAULT 'main';


ALTER TABLE git_workspaces ADD COLUMN common_workspace_id VARCHAR(64) NOT NULL DEFAULT '';


ALTER TABLE git_workspaces ADD COLUMN worktree_name VARCHAR(255) NOT NULL DEFAULT '';


ALTER TABLE git_workspaces ADD COLUMN gitdir_rel VARCHAR(1024) NOT NULL DEFAULT '';


CREATE UNIQUE INDEX uk_git_workspaces_root ON git_workspaces(root_path);


CREATE INDEX idx_git_workspaces_status ON git_workspaces(status, updated_at);


CREATE INDEX idx_git_workspaces_common ON git_workspaces(common_workspace_id, status);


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
			created_at   DATETIME(3) NOT NULL DEFAULT CURRENT_TIMESTAMP(3),
			PRIMARY KEY (workspace_id, commit_sha, path_hash)
		);


CREATE INDEX idx_git_tree_parent ON git_workspace_tree_nodes(workspace_id, commit_sha, parent_path_hash);


CREATE TABLE IF NOT EXISTS git_workspace_git_state (
			workspace_id      VARCHAR(64) PRIMARY KEY,
			checkpoint_commit VARCHAR(64) NOT NULL DEFAULT '',
			storage_type      VARCHAR(32) NOT NULL DEFAULT '',
			storage_ref       TEXT NOT NULL,
			storage_ref_hash  VARCHAR(64) NOT NULL DEFAULT '',
			checksum_sha256   VARCHAR(128) NOT NULL DEFAULT '',
			size_bytes        BIGINT NOT NULL DEFAULT 0,
			content_blob      LONGBLOB,
			created_at        DATETIME(3) NOT NULL DEFAULT CURRENT_TIMESTAMP(3),
			updated_at        DATETIME(3) NOT NULL DEFAULT CURRENT_TIMESTAMP(3) ON UPDATE CURRENT_TIMESTAMP(3)
		);


CREATE INDEX idx_git_state_ref_hash ON git_workspace_git_state(storage_ref_hash);


CREATE TABLE IF NOT EXISTS git_workspace_object_packs (
			workspace_id    VARCHAR(64) NOT NULL,
			pack_id         VARCHAR(64) NOT NULL,
			checksum_sha256 VARCHAR(128) NOT NULL DEFAULT '',
			size_bytes      BIGINT NOT NULL DEFAULT 0,
			content_blob    LONGBLOB,
			created_at      DATETIME(3) NOT NULL DEFAULT CURRENT_TIMESTAMP(3),
			PRIMARY KEY (workspace_id, pack_id)
		);


CREATE INDEX idx_git_object_packs_created ON git_workspace_object_packs(workspace_id, created_at);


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
			content_blob    LONGBLOB,
			created_at      DATETIME(3) NOT NULL DEFAULT CURRENT_TIMESTAMP(3),
			updated_at      DATETIME(3) NOT NULL DEFAULT CURRENT_TIMESTAMP(3) ON UPDATE CURRENT_TIMESTAMP(3),
			PRIMARY KEY (workspace_id, path_hash)
		);


CREATE INDEX idx_git_overlay_op ON git_workspace_overlay(workspace_id, op);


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
			created_at      DATETIME(3) NOT NULL DEFAULT CURRENT_TIMESTAMP(3),
			updated_at      DATETIME(3) NOT NULL DEFAULT CURRENT_TIMESTAMP(3) ON UPDATE CURRENT_TIMESTAMP(3),
			sealed_at       DATETIME(3)
		);


ALTER TABLE fs_layers ADD COLUMN parent_layer_id VARCHAR(64) NOT NULL DEFAULT '';


ALTER TABLE fs_layers ADD COLUMN origin_seq BIGINT NOT NULL DEFAULT 0;


ALTER TABLE fs_layers ADD COLUMN origin_checkpoint_id VARCHAR(64) NOT NULL DEFAULT '';


ALTER TABLE fs_layers ADD COLUMN root_layer_id VARCHAR(64) NOT NULL DEFAULT '';


ALTER TABLE fs_layers ADD COLUMN depth INT NOT NULL DEFAULT 0;


ALTER TABLE fs_layers ADD COLUMN origin VARCHAR(32) NOT NULL DEFAULT 'create';


UPDATE fs_layers SET root_layer_id = layer_id WHERE root_layer_id = '' OR root_layer_id IS NULL;


CREATE INDEX idx_fs_layers_state ON fs_layers(state, updated_at);


CREATE INDEX idx_fs_layers_base_root ON fs_layers(base_root_path);


CREATE INDEX idx_fs_layers_name ON fs_layers(name, updated_at);


CREATE INDEX idx_fs_layers_parent ON fs_layers(parent_layer_id, state);


CREATE INDEX idx_fs_layers_root ON fs_layers(root_layer_id);


CREATE TABLE IF NOT EXISTS fs_layer_tags (
			layer_id   VARCHAR(64) NOT NULL,
			tag_key    VARCHAR(255) NOT NULL,
			tag_value  VARCHAR(255) NOT NULL DEFAULT '',
			created_at DATETIME(3) NOT NULL DEFAULT CURRENT_TIMESTAMP(3),
			PRIMARY KEY (layer_id, tag_key)
		);


CREATE INDEX idx_fs_layer_tags_kv ON fs_layer_tags(tag_key, tag_value);


CREATE INDEX idx_fs_layer_tags_key ON fs_layer_tags(tag_key);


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
			content_blob     LONGBLOB,
			content_type     VARCHAR(255),
			content_text     LONGTEXT,
			checksum_sha256  VARCHAR(128) NOT NULL DEFAULT '',
			size_bytes       BIGINT NOT NULL DEFAULT 0,
			mode             INT NOT NULL DEFAULT 420,
			entry_seq        BIGINT NOT NULL DEFAULT 0,
			created_at       DATETIME(3) NOT NULL DEFAULT CURRENT_TIMESTAMP(3),
			updated_at       DATETIME(3) NOT NULL DEFAULT CURRENT_TIMESTAMP(3) ON UPDATE CURRENT_TIMESTAMP(3),
			PRIMARY KEY (layer_id, path_hash, entry_seq)
		);


CREATE INDEX idx_fs_layer_entries_parent ON fs_layer_entries(layer_id, parent_path_hash);


CREATE INDEX idx_fs_layer_entries_seq ON fs_layer_entries(layer_id, entry_seq);


CREATE INDEX idx_fs_layer_entries_op ON fs_layer_entries(layer_id, op);


CREATE INDEX idx_fs_layer_entries_storage_ref ON fs_layer_entries(storage_ref_hash, storage_ref(255));


CREATE TABLE IF NOT EXISTS fs_layer_events (
			event_id        VARCHAR(64) PRIMARY KEY,
			layer_id        VARCHAR(64) NOT NULL,
			seq             BIGINT NOT NULL,
			actor_id        VARCHAR(255) NOT NULL DEFAULT '',
			op              VARCHAR(32) NOT NULL,
			path            VARCHAR(1024) NOT NULL,
			before_json     JSON,
			after_json      JSON,
			idempotency_key VARCHAR(255) NOT NULL DEFAULT '',
			created_at      DATETIME(3) NOT NULL DEFAULT CURRENT_TIMESTAMP(3)
		);


CREATE UNIQUE INDEX uk_fs_layer_events_seq ON fs_layer_events(layer_id, seq);


CREATE INDEX idx_fs_layer_events_created ON fs_layer_events(layer_id, created_at);


CREATE TABLE IF NOT EXISTS fs_layer_checkpoints (
			checkpoint_id VARCHAR(64) PRIMARY KEY,
			layer_id      VARCHAR(64) NOT NULL,
			durable_seq   BIGINT NOT NULL DEFAULT 0,
			label         VARCHAR(255) NOT NULL DEFAULT '',
			created_at    DATETIME(3) NOT NULL DEFAULT CURRENT_TIMESTAMP(3)
		);


CREATE INDEX idx_fs_layer_checkpoints_layer ON fs_layer_checkpoints(layer_id, created_at);


CREATE TABLE IF NOT EXISTS journals (
			tenant_id      VARCHAR(64)  NOT NULL,
			journal_id     VARCHAR(64)  NOT NULL,
			kind           VARCHAR(64)  NOT NULL,
			title          VARCHAR(255) NULL,
			actor_type     VARCHAR(64)  NULL,
			actor_id       VARCHAR(255) NULL,
			source         VARCHAR(64)  NULL,
			meta           JSON         NULL,
			retention      JSON         NULL,
			next_seq       BIGINT       NOT NULL DEFAULT 1,
			genesis        JSON         NOT NULL,
			create_hash    VARCHAR(128) NOT NULL,
			genesis_hash   VARCHAR(128) NOT NULL,
			head_hash      VARCHAR(128) NOT NULL,
			created_at     DATETIME(3)  NOT NULL DEFAULT CURRENT_TIMESTAMP(3),
			updated_at     DATETIME(3)  NOT NULL DEFAULT CURRENT_TIMESTAMP(3),
			closed_at      DATETIME(3)  NULL,
			PRIMARY KEY (tenant_id, journal_id),
			KEY idx_kind_created (tenant_id, kind, created_at, journal_id),
			KEY idx_actor_created (tenant_id, actor_type, actor_id, created_at, journal_id)
		);


CREATE TABLE IF NOT EXISTS journal_labels (
			tenant_id    VARCHAR(64)  NOT NULL,
			label_key    VARCHAR(128) NOT NULL,
			label_hash   VARCHAR(128) NOT NULL,
			label_value  TEXT         NOT NULL,
			journal_id   VARCHAR(64)  NOT NULL,
			created_at   DATETIME(3)  NOT NULL,
			source_seq   BIGINT       NULL,
			PRIMARY KEY (tenant_id, label_key, label_hash, created_at, journal_id),
			UNIQUE KEY uk_label_journal (tenant_id, journal_id, label_key, label_hash),
			KEY idx_journal (tenant_id, journal_id)
		);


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
			created_at       DATETIME(3)  NOT NULL DEFAULT CURRENT_TIMESTAMP(3),
			expires_at       DATETIME(3)  NULL,
			PRIMARY KEY (tenant_id, journal_id, append_id),
			KEY idx_created (tenant_id, created_at),
			KEY idx_expires (tenant_id, expires_at)
		);


CREATE TABLE IF NOT EXISTS journal_entries (
			tenant_id        VARCHAR(64)  NOT NULL,
			journal_id       VARCHAR(64)  NOT NULL,
			seq              BIGINT       NOT NULL,
			entry_id         VARCHAR(64)  NOT NULL,
			type             VARCHAR(128) NOT NULL,
			schema_version   INT          NOT NULL DEFAULT 1,
			status           VARCHAR(64)  NULL,
			occurred_at      DATETIME(3)  NOT NULL,
			observed_at      DATETIME(3)  NOT NULL DEFAULT CURRENT_TIMESTAMP(3),
			actor_type       VARCHAR(64)  NULL,
			actor_id         VARCHAR(255) NULL,
			source           VARCHAR(64)  NOT NULL,
			parent_entry_id  VARCHAR(64)  NULL,
			correlation_id   VARCHAR(128) NULL,
			subjects         JSON         NULL,
			summary          JSON         NULL,
			artifact_refs    JSON         NULL,
			prev_hash        VARCHAR(128) NOT NULL,
			entry_hash       VARCHAR(128) NOT NULL,
			PRIMARY KEY (tenant_id, journal_id, seq),
			UNIQUE KEY uk_entry_id (tenant_id, entry_id),
			KEY idx_type_observed (tenant_id, type, observed_at, journal_id, seq),
			KEY idx_type_status_observed (tenant_id, type, status, observed_at, journal_id, seq),
			KEY idx_status_observed (tenant_id, status, observed_at, journal_id, seq),
			KEY idx_actor_observed (tenant_id, actor_type, actor_id, observed_at, journal_id, seq),
			KEY idx_parent_observed (tenant_id, parent_entry_id, observed_at, journal_id, seq),
			KEY idx_correlation_observed (tenant_id, correlation_id, observed_at, journal_id, seq)
		);


CREATE TABLE IF NOT EXISTS journal_entry_subjects (
			tenant_id      VARCHAR(64)  NOT NULL,
			subject_type   VARCHAR(64)  NOT NULL,
			subject_hash   VARCHAR(128) NOT NULL,
			subject_id     TEXT         NOT NULL,
			occurred_at    DATETIME(3)  NOT NULL,
			observed_at    DATETIME(3)  NOT NULL,
			journal_id     VARCHAR(64)  NOT NULL,
			seq            BIGINT       NOT NULL,
			entry_id       VARCHAR(64)  NOT NULL,
			PRIMARY KEY (tenant_id, subject_type, subject_hash, observed_at, journal_id, seq),
			KEY idx_entry (tenant_id, entry_id),
			KEY idx_journal_seq (tenant_id, journal_id, seq)
		);


CREATE TABLE IF NOT EXISTS vault_deks (
			tenant_id    VARCHAR(64) PRIMARY KEY,
			wrapped_dek  BLOB NOT NULL,
			created_at   DATETIME(3) NOT NULL DEFAULT CURRENT_TIMESTAMP(3)
		);


CREATE TABLE IF NOT EXISTS vault_secrets (
			secret_id    VARCHAR(64) PRIMARY KEY,
			tenant_id    VARCHAR(64) NOT NULL,
			name         VARCHAR(255) NOT NULL,
			secret_type  VARCHAR(32) NOT NULL DEFAULT 'generic',
			revision     BIGINT NOT NULL DEFAULT 1,
			created_by   VARCHAR(255) NOT NULL,
			created_at   DATETIME(3) NOT NULL DEFAULT CURRENT_TIMESTAMP(3),
			updated_at   DATETIME(3) NOT NULL DEFAULT CURRENT_TIMESTAMP(3),
			deleted_at   DATETIME(3),
			UNIQUE INDEX uk_vault_secrets_tenant_name (tenant_id, name),
			INDEX idx_vault_secrets_tenant (tenant_id)
		);


CREATE TABLE IF NOT EXISTS vault_secret_fields (
			secret_id       VARCHAR(64) NOT NULL,
			field_name      VARCHAR(255) NOT NULL,
			encrypted_value BLOB NOT NULL,
			nonce           BLOB NOT NULL,
			PRIMARY KEY (secret_id, field_name)
		);


CREATE TABLE IF NOT EXISTS vault_tokens (
			token_id      VARCHAR(64) PRIMARY KEY,
			tenant_id     VARCHAR(64) NOT NULL,
			agent_id      VARCHAR(255) NOT NULL,
			task_id       VARCHAR(255),
			scope_json    JSON NOT NULL,
			issued_at     DATETIME(3) NOT NULL DEFAULT CURRENT_TIMESTAMP(3),
			expires_at    DATETIME(3) NOT NULL,
			revoked_at    DATETIME(3),
			revoked_by    VARCHAR(255),
			revoke_reason VARCHAR(255),
			INDEX idx_vault_token_tenant (tenant_id),
			INDEX idx_vault_token_agent (agent_id)
		);


CREATE TABLE IF NOT EXISTS vault_grants (
			grant_id       VARCHAR(64) PRIMARY KEY,
			tenant_id      VARCHAR(64) NOT NULL,
			issuer         VARCHAR(256) NOT NULL,
			principal_type VARCHAR(16) NOT NULL,
			agent          VARCHAR(128) NOT NULL,
			scope_json     JSON NOT NULL,
			perm           VARCHAR(8) NOT NULL,
			label_hint     VARCHAR(128),
			issued_at      DATETIME(3) NOT NULL DEFAULT CURRENT_TIMESTAMP(3),
			expires_at     DATETIME(3) NOT NULL,
			revoked_at     DATETIME(3),
			revoked_by     VARCHAR(128),
			revoke_reason  VARCHAR(256),
			INDEX idx_vault_grants_tenant (tenant_id),
			INDEX idx_vault_grants_expires (expires_at)
		);


CREATE TABLE IF NOT EXISTS vault_audit_log (
			event_id     VARCHAR(64) PRIMARY KEY,
			tenant_id    VARCHAR(64) NOT NULL,
			event_type   VARCHAR(32) NOT NULL,
			token_id     VARCHAR(64),
			agent_id     VARCHAR(255),
			task_id      VARCHAR(255),
			secret_name  VARCHAR(255),
			field_name   VARCHAR(255),
			adapter      VARCHAR(16),
			detail_json  JSON,
			timestamp    DATETIME(3) NOT NULL DEFAULT CURRENT_TIMESTAMP(3),
			INDEX idx_vault_audit_tenant_time (tenant_id, timestamp),
			INDEX idx_vault_audit_secret (secret_name, timestamp)
		);


ALTER TABLE file_nodes ADD COLUMN content_layout VARCHAR(32) NOT NULL DEFAULT '';


ALTER TABLE file_nodes ADD COLUMN extent_ino BIGINT UNSIGNED NULL;


CREATE INDEX idx_file_nodes_extent_ino ON file_nodes(extent_ino);


ALTER TABLE contents ADD COLUMN content_layout VARCHAR(32) NOT NULL DEFAULT '';


CREATE TABLE IF NOT EXISTS jfs_setting (
			name  VARCHAR(255) NOT NULL PRIMARY KEY,
			value MEDIUMTEXT NOT NULL
		);


CREATE TABLE IF NOT EXISTS jfs_counter (
			name  VARCHAR(255) NOT NULL PRIMARY KEY,
			value BIGINT NOT NULL
		);


CREATE TABLE IF NOT EXISTS jfs_node (
			inode         BIGINT UNSIGNED NOT NULL PRIMARY KEY,
			type          TINYINT UNSIGNED NOT NULL,
			flags         TINYINT UNSIGNED NOT NULL DEFAULT 0,
			mode          SMALLINT UNSIGNED NOT NULL,
			uid           INT UNSIGNED NOT NULL DEFAULT 0,
			gid           INT UNSIGNED NOT NULL DEFAULT 0,
			atime         BIGINT NOT NULL,
			mtime         BIGINT NOT NULL,
			ctime         BIGINT NOT NULL,
			atimensec     SMALLINT NOT NULL DEFAULT 0,
			mtimensec     SMALLINT NOT NULL DEFAULT 0,
			ctimensec     SMALLINT NOT NULL DEFAULT 0,
			nlink         INT UNSIGNED NOT NULL,
			length        BIGINT UNSIGNED NOT NULL DEFAULT 0,
			rdev          INT UNSIGNED NOT NULL DEFAULT 0,
			parent        BIGINT UNSIGNED NOT NULL DEFAULT 0,
			access_acl_id INT UNSIGNED NOT NULL DEFAULT 0,
			default_acl_id INT UNSIGNED NOT NULL DEFAULT 0,
			tier_id       TINYINT UNSIGNED NOT NULL DEFAULT 0
		);


CREATE TABLE IF NOT EXISTS jfs_edge (
			id     BIGINT NOT NULL AUTO_INCREMENT PRIMARY KEY,
			parent BIGINT UNSIGNED NOT NULL,
			name   VARBINARY(255) NOT NULL,
			inode  BIGINT UNSIGNED NOT NULL,
			type   TINYINT UNSIGNED NOT NULL,
			UNIQUE KEY uk_jfs_edge (parent, name),
			KEY idx_jfs_edge_inode (inode)
		);


CREATE TABLE IF NOT EXISTS jfs_symlink (
			inode  BIGINT UNSIGNED NOT NULL PRIMARY KEY,
			target VARBINARY(4096) NOT NULL
		);


CREATE TABLE IF NOT EXISTS jfs_chunk (
			id     BIGINT NOT NULL AUTO_INCREMENT PRIMARY KEY,
			inode  BIGINT UNSIGNED NOT NULL,
			indx   INT UNSIGNED NOT NULL,
			slices LONGBLOB NOT NULL,
			UNIQUE KEY uk_jfs_chunk (inode, indx)
		);


CREATE TABLE IF NOT EXISTS jfs_chunk_ref (
			chunkid BIGINT UNSIGNED NOT NULL PRIMARY KEY,
			size    INT UNSIGNED NOT NULL,
			refs    INT NOT NULL,
			KEY idx_jfs_chunk_ref_refs (refs)
		);


CREATE TABLE IF NOT EXISTS jfs_delslices (
			chunkid BIGINT UNSIGNED NOT NULL PRIMARY KEY,
			deleted BIGINT NOT NULL,
			slices  LONGBLOB NOT NULL
		);


CREATE TABLE IF NOT EXISTS jfs_session2 (
			sid    BIGINT UNSIGNED NOT NULL PRIMARY KEY,
			expire BIGINT NOT NULL,
			info   BLOB NULL
		);


CREATE TABLE IF NOT EXISTS jfs_sustained (
			id    BIGINT NOT NULL AUTO_INCREMENT PRIMARY KEY,
			sid   BIGINT UNSIGNED NOT NULL,
			inode BIGINT UNSIGNED NOT NULL,
			UNIQUE KEY uk_jfs_sustained (sid, inode)
		);


CREATE INDEX idx_jfs_sustained_inode ON jfs_sustained(inode);


CREATE TABLE IF NOT EXISTS jfs_delfile (
			inode  BIGINT UNSIGNED NOT NULL PRIMARY KEY,
			length BIGINT UNSIGNED NOT NULL,
			expire BIGINT NOT NULL
		);


CREATE TABLE IF NOT EXISTS jfs_flock (
			id    BIGINT NOT NULL AUTO_INCREMENT PRIMARY KEY,
			inode BIGINT UNSIGNED NOT NULL,
			sid   BIGINT UNSIGNED NOT NULL,
			owner BIGINT NOT NULL,
			ltype TINYINT UNSIGNED NOT NULL,
			UNIQUE KEY uk_jfs_flock (inode, sid, owner)
		);


CREATE TABLE IF NOT EXISTS jfs_plock (
			id      BIGINT NOT NULL AUTO_INCREMENT PRIMARY KEY,
			inode   BIGINT UNSIGNED NOT NULL,
			sid     BIGINT UNSIGNED NOT NULL,
			owner   BIGINT NOT NULL,
			records BLOB NOT NULL,
			UNIQUE KEY uk_jfs_plock (inode, sid, owner)
		);


CREATE TABLE IF NOT EXISTS slice_compact_tasks (
			task_id       VARCHAR(64) PRIMARY KEY,
			extent_ino    BIGINT UNSIGNED NOT NULL,
			chunk         INT UNSIGNED NOT NULL,
			status        VARCHAR(20) NOT NULL,
			attempt_count INT NOT NULL DEFAULT 0,
			max_attempts  INT NOT NULL DEFAULT 0,
			receipt       VARCHAR(128) NULL,
			leased_at     DATETIME(3) NULL,
			lease_until   DATETIME(3) NULL,
			available_at  DATETIME(3) NOT NULL DEFAULT CURRENT_TIMESTAMP(3),
			last_error    TEXT NULL,
			created_at    DATETIME(3) NOT NULL DEFAULT CURRENT_TIMESTAMP(3),
			updated_at    DATETIME(3) NOT NULL DEFAULT CURRENT_TIMESTAMP(3),
			completed_at  DATETIME(3) NULL
		);


CREATE UNIQUE INDEX uk_slice_compact_ino_chunk ON slice_compact_tasks(extent_ino, chunk);


CREATE INDEX idx_slice_compact_claim ON slice_compact_tasks(status, available_at, lease_until, created_at);


CREATE TABLE IF NOT EXISTS block_gc_tasks (
			task_id       VARCHAR(64) PRIMARY KEY,
			block_key     VARCHAR(512) NOT NULL,
			extent_ino    BIGINT UNSIGNED NULL,
			size_bytes    BIGINT NOT NULL DEFAULT 0,
			status        VARCHAR(20) NOT NULL,
			attempt_count INT NOT NULL DEFAULT 0,
			max_attempts  INT NOT NULL DEFAULT 0,
			receipt       VARCHAR(128) NULL,
			leased_at     DATETIME(3) NULL,
			lease_until   DATETIME(3) NULL,
			available_at  DATETIME(3) NOT NULL DEFAULT CURRENT_TIMESTAMP(3),
			last_error    TEXT NULL,
			created_at    DATETIME(3) NOT NULL DEFAULT CURRENT_TIMESTAMP(3),
			updated_at    DATETIME(3) NOT NULL DEFAULT CURRENT_TIMESTAMP(3),
			completed_at  DATETIME(3) NULL
		);


CREATE UNIQUE INDEX uk_block_gc_block_key ON block_gc_tasks(block_key);


CREATE INDEX idx_block_gc_claim ON block_gc_tasks(status, available_at, lease_until, created_at);
