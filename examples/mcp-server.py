#!/usr/bin/env python3
"""A minimal Open Voice OS integration: one tool, standard library only.

Add it on the Integrations page:
  {"mcpServers": {"dice": {"command": "python3", "args": ["/path/to/mcp-server.py"]}}}
"""
import json
import random
import sys

TOOL = {
    "name": "roll",
    "description": "Roll a die",
    "inputSchema": {"type": "object", "properties": {"sides": {"type": "integer"}}},
}

for line in sys.stdin:
    message = json.loads(line)
    if "id" not in message:
        continue
    method = message["method"]
    if method == "initialize":
        result = {"protocolVersion": "2025-06-18", "capabilities": {"tools": {}}}
    elif method == "tools/list":
        result = {"tools": [TOOL]}
    else:
        sides = int(message["params"].get("arguments", {}).get("sides", 6))
        result = {"content": [{"type": "text", "text": str(random.randint(1, max(2, sides)))}]}
    print(json.dumps({"jsonrpc": "2.0", "id": message["id"], "result": result}), flush=True)
