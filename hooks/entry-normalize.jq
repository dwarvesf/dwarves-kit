# entry-normalize.jq -- rename codex, agy, devin hook fields to Claude Code normal form.
def ne: if type == "string" and length > 0 then . else null end;
def opt($k; $v): if $v != null then {($k): $v} else {} end;
def agy_tool:
  if . == "run_command" then "Bash"
  elif . == "read_file" or . == "view_file" then "Read"
  elif . == "write_file" then "Write"
  elif . == "edit_file" or . == "replace_file_content" or . == "multi_replace_file_content" then "Edit"
  elif . == "grep_search" then "Grep"
  elif . == "find_by_name" then "Glob"
  else . end;
def devin_tool:
  if . == "exec" then "Bash"
  elif . == "read" then "Read"
  elif . == "write" then "Write"
  elif . == "edit" or . == "apply_patch" then "Edit"
  elif . == "grep" then "Grep"
  elif . == "glob" then "Glob"
  else . end;

if type != "object" then error("payload must be a JSON object")
elif $runtime == "codex" then
  . + {
    hook_event_name: (.hook_event_name // $event),
    cwd: ((.cwd | ne) // $pwd),
    assistant_response: (.assistant_response // .last_assistant_message // "")
  }
elif $runtime == "agy" then
  ((.toolCall | objects | .args | objects) // {}) as $a
  | ((.toolCall.name? // .tool_name) | if type == "string" then agy_tool else null end) as $tn
  | (((.tool_input | objects) // {})
     + opt("command"; $a.CommandLine)
     + opt("file_path"; ($a.Path // $a.AbsolutePath // $a.TargetFile))
     + opt("content"; ($a.Content // $a.CodeContent))
     + opt("old_string"; $a.TargetContent)
     + opt("new_string"; $a.ReplacementContent)) as $ti
  | . + {
      hook_event_name: (.hookEventName // .hook_event_name // $event),
      cwd: ((.cwd | ne) // ((.workspacePaths | if type == "array" then .[0] else null end) | ne) // $pwd),
      stop_hook_active: (.continuationActive // .stop_hook_active // false),
      assistant_response: ""
    }
    + opt("session_id"; (.conversationId // .session_id))
    + opt("transcript_path"; (.transcriptPath // .transcript_path))
    + opt("tool_name"; $tn)
    + (if (.toolCall != null or .tool_input != null) then {tool_input: $ti} else {} end)
elif $runtime == "devin" then
  ((.tool_input | objects) // {}) as $raw_ti
  | ($raw_ti + opt("file_path"; ($raw_ti.file_path // $raw_ti.path // $raw_ti.file))) as $ti
  | . + {
      hook_event_name: (.hook_event_name // $event),
      cwd: (($raw_ti.workdir | ne) // ($devin_dir | ne) // (.cwd | ne) // $pwd),
      transcript_path: (.transcript_path // ""),
      assistant_response: (.assistant_response // .last_assistant_message // "")
    }
    + opt("tool_name"; (if (.tool_name | type) == "string" then (.tool_name | devin_tool) else null end))
    + (if .tool_input != null then {tool_input: $ti} else {} end)
else
  error("unknown runtime: \($runtime)")
end
