package datastore

import (
	"context"
	"database/sql"
)

type rowsQueryer interface {
	QueryContext(ctx context.Context, query string, args ...any) (*sql.Rows, error)
}

// queryRows scans every row of query with scan and closes the rows before it
// returns, so a transaction can issue its next statement on the same connection.
func queryRows[T any](ctx context.Context, q rowsQueryer, scan func(*sql.Rows) (T, error), query string, args ...any) ([]T, error) {
	rows, err := q.QueryContext(ctx, query, args...)
	if err != nil {
		return nil, err
	}
	defer func() { _ = rows.Close() }()
	var out []T
	for rows.Next() {
		v, err := scan(rows)
		if err != nil {
			return nil, err
		}
		out = append(out, v)
	}
	return out, rows.Err()
}

func scanString(rows *sql.Rows) (string, error) {
	var v string
	err := rows.Scan(&v)
	return v, err
}

func scanUint64(rows *sql.Rows) (uint64, error) {
	var v uint64
	err := rows.Scan(&v)
	return v, err
}
