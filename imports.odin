// Inlined at the top of meshopt/meshoptimizer.odin by odin-c-bindgen.
when ODIN_ARCH == .wasm32 {
	foreign import lib "meshopt_wasm.o"
} else when ODIN_OS == .Windows {
	foreign import lib "meshopt_windows.lib"
} else when ODIN_OS == .Darwin {
	foreign import lib "meshopt_macos.a"
} else when ODIN_OS == .Linux {
	foreign import lib "meshopt_linux.a"
} else {
	#panic("meshopt: unsupported platform")
}
