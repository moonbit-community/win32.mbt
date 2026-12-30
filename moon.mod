// Learn more about moon.mod configuration:
// https://docs.moonbitlang.com/en/latest/toolchain/moon/module.html
//
// To add a dependency, run this command in your terminal:
//   moon add moonbitlang/x
//
// Or manually declare it in `import`, for example:
// import {
//   "moonbitlang/x@0.5.6",
// }

name = "moonbit-community/win32"

version = "0.1.0"

readme = "README.mbt.md"

repository = "https://github.com/moonbit-community/win32.mbt"

license = "Apache-2.0"

keywords = [ "winmd", "metadata", "windows" ]

description = "A MoonBit parser and semantic model for Windows Metadata (WinMD) files."

import {
  "moonbitlang/async@0.22.11",
  "moonbitlang/x@0.5.6",
}

preferred_target = "native"
