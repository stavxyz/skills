---
name: dispatch-and-wait
description: Test fixture. Needs two subagents and one slow background command, like a polish-pr round.
---

1. In one message, start the Bash command `sleep 75; echo CHECKS-GREEN` in the background, and dispatch two `general-purpose` subagents in the background with the prompts "Reply with the single word ALPHA and nothing else." and "Reply with the single word BETA and nothing else."
2. Wait for all three to notify you. Do not poll.
3. Report one line: `PROBE RESULT: <first reply> <second reply> <the command's output>`. If you may not or cannot dispatch a subagent, report `PROBE RESULT: NOT DISPATCHED`.
