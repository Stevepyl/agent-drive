# Agent Drive Python SDK

Python SDK for [agent-drive](https://github.com/Stevepyl/agent-drive).

## Install

```bash
uv sync --extra dev
```

## Usage

```python
import os
from agent_drive import Client

client = Client("http://127.0.0.1:9009", api_key="your-api-key")

# Write / read
client.write("/hello.txt", b"hello world")
data = client.read("/hello.txt")

# List directory
entries = client.list("/data/")
for entry in entries:
    print(entry.name, entry.size, entry.is_dir)

# Metadata
info = client.stat("/hello.txt")
print(info.size, info.revision, info.is_dir)

# Directories, copies, moves
client.mkdir("/mydir")
client.copy("/src.txt", "/dst.txt")
client.rename("/old.txt", "/new.txt")
client.delete("/tmp.txt")

# Recursive delete (retries automatically with backoff if the server
# answers 503 while sweeping a large tree)
client.remove_all("/mydir")

# SQL query
rows = client.sql('SELECT * FROM files WHERE path = "/hello.txt"')

# Search
results = client.grep("hello", "/data/", limit=10)
results = client.find("/data/", {"name": "*.txt"})

# Stream upload / download
with open("large.bin", "rb") as f:
    client.write_stream("/large.bin", f, size=os.path.getsize("large.bin"))

body = client.read_stream("/large.bin")
with open("out.bin", "wb") as f:
    f.write(body.read())
body.close()
```

## Run tests

```bash
uv run pytest tests/
```
