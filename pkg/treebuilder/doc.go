// Package treebuilder defines how parser output is mapped into the agent-drive path
// namespace while preserving the original file.
//
// P0 only reserves this interface boundary. Concrete tree-building heuristics
// and semantic processors arrive in later phases.
package treebuilder
