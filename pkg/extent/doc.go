// Package extent wires JuiceFS vfs.VFS and object storage to agent-drive's HTTP
// meta engine for content_layout=extent files. AgentDriveFS stays the kernel
// frontend and calls VFS for Open/SetAttr/Write/Read/Flush/Release.
package extent
