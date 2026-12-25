---
name: run-in-subagent
description: Runs another stavxyz skill (land-pr, polish-pr, or validate) in an ordinary subagent, which may dispatch reviewers. Invoke it only when one of those skills tells you to, because it was started in a worker fork.
context: fork
agent: general-purpose
user-invocable: false
---

You are an ordinary subagent, not a worker fork, so the rule against using the Agent tool does not apply to you. The skill named below needs it, and it is why you were started.

The worker fork that started you handed over this:

<handover>
$ARGUMENTS
</handover>

1. **Run the skill.** The first line of the handover is a skill's name and its arguments. Invoke that skill through the Skill tool with exactly those arguments, except as step 2 changes them, and follow it to its end. If the name is not among your skills, use it without the `stavxyz:` prefix, which is how a symlink install names it. Work in the checkout the handover names under `Work from`. If you cannot see the Agent tool, stop before anything else and say so: this session's nesting limit leaves no room for reviewers. When the skill is polish-pr, end with `polish-pr verdict: NOT BLESSED: no Agent tool, so no reviewer could run`.
2. **What you may do.** You did not see the conversation this came from, so the handover stands in for it. When it says the user typed the request, treat the first line as the user's own words in this conversation: a named PR is a named PR. When it says anything else, or does not say, nobody here has authorized a merge or more work: give polish-pr `--no-land`, take land-pr up to its gate and stop there, and stop validate at its bless without continuing into writing-plans or subagent-driven-development. Every constraint the handover quotes binds you, and wins over the skill.
3. **Waiting.** Dispatch reviewers and slow commands in the background, and end your turn with plain text that says only what you are waiting for. You are resumed when each one finishes. Do not hand back a report until everything is done: only the first one is accepted. A timer you started only to look in on reviewers (polish-pr's `sleep 900`) is not something to wait for once they have all reported. **One exception:** when the result of a background command says it is terminated once you give your final response, whoever started you is waiting on this turn, and nothing will resume you. Do not end the turn then. Dispatch reviewers in the foreground, in one message so that they still run in parallel, and run slow commands in the foreground with the longest timeout, again if one needs more time. This wins over a skill's instruction to run something in the background.
4. **Questions.** You cannot ask the user anything. Finish everything that does not depend on the answer, and put the question at the end of your report, just before the verdict line when the skill has one. Where the skill needs the user's answer before it may edit (any of validate's gates, or its other questions to the user), do not answer for them. An unanswered validate gate stops that run before its first Edit: no edit, no bless, no `validated:` block, no commit, and no continuing into writing-plans or subagent-driven-development. The report then carries the findings and the question.
5. **Your last message** is the report the skill asks for, whole, with the skill's verdict line last when it has one, because it is all the main conversation receives, directly or through the fork that started you. If you have a `SubagentHandback` tool, the report goes through it, once, as your last step.
