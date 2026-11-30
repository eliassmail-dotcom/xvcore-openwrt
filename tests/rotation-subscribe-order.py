#!/usr/bin/env python3
"""Ensure the managed apply is invoked only after subscribe.lua releases _sub_rule.lock."""
import pathlib,sys
source=pathlib.Path(sys.argv[1]).read_text()
close=source.rindex("update_lock:close()")
apply=source.index('/usr/libexec/xvcore-refresh-rotation apply')
seed=source.index("rotation_apply_action = nodes_changed")
assert seed < close < apply, (seed,close,apply)
assert source.count('/usr/libexec/xvcore-refresh-rotation apply')==1
assert 'if rotation_dir and rotation_apply_action then' in source[close:apply+200]
print("managed apply is deferred until after update_lock:close()")
