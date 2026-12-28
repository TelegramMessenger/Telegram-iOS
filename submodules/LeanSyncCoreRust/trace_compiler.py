#!/usr/bin/env python3
import json
import os
from pathlib import Path
import sys

args = sys.argv[1:]
if "--test" in args:
    root = Path(__file__).resolve().parent
    for index, arg in enumerate(args):
        if arg.endswith(".rs") and Path(arg).is_file():
            source = Path(arg).resolve()
            wrapper = Path(os.environ["TRACE_WRAPPERS"]) / source.name
            code = f'#[path = {json.dumps(str(root / "assertion_trace.rs"))}] mod assertion_trace;\n'
            for name in ["assert", "assert_eq", "assert_ne"]:
                code += f"""#[allow(unused_macros)]
macro_rules! {name} {{
    ($($tokens:tt)*) => {{{{
        ::std::{name}!($($tokens)*);
        $crate::assertion_trace::record(file!(), line!(), column!());
    }}}};
}}
"""
            wrapper.write_text(code + f'include!({json.dumps(str(source))});\n')
            args[index] = str(wrapper)
            break
os.execvp(args[0], args)
