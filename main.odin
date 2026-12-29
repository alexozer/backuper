package main

import "core:fmt"
import "core:os"
import "core:mem"
import "core:strings"
import vmem "core:mem/virtual"
import "base:runtime"

ENV: map[string]string

DIRS := []string{
    "Documents",
    "Pictures",
    "Movies",
    "Library/Application Support/Anki2",
}

EXCLUDE_PATTERNS := []string{
    "node_modules/**", ".cache/**",         ".zig-cache/**", "zig-out/**",
    "zig-pkg/**",      ".vscode/**",        ".npm/**",       ".vscode-server/**",
    "*.photoslibrary", ".DS_Store",         "build*/**",     "Photo Booth Library",
    "target/debug/**", "target/release/**", "Music/Music",
}

ResticConfig :: struct {
    name: string,
    restic_repository: string,
    restic_password: string,
    aws_access_key_id: Maybe(string),
    aws_secret_access_key: Maybe(string),
}

make_env_map :: proc(alloc: runtime.Allocator) -> map[string]string {
    env := make(map[string]string, alloc)
    
    vars, err := os.environ(alloc)
    ensure(err == nil)

    for v in vars {
        split, err := strings.split(v, "=")
        ensure(err == nil)
        env[split[0]] = split[1]
    }

    return env
}

get_restic_configs :: proc(alloc: runtime.Allocator) -> []ResticConfig {
    nas_config: ResticConfig
    nas_config.name = "NAS REST"
    nas_config.restic_repository = ENV["BACKUPER_NAS_REPOSITORY"]
    nas_config.restic_password = ENV["BACKUPER_PASSWORD"]

    cloud_config: ResticConfig
    cloud_config.name = "Cloud B2"
    cloud_config.restic_repository = ENV["BACKUPER_AWS_REPOSITORY"]
    cloud_config.restic_password = ENV["BACKUPER_PASSWORD"]
    cloud_config.aws_access_key_id = ENV["BACKUPER_AWS_ACCESS_KEY_ID"]
    cloud_config.aws_secret_access_key = ENV["BACKUPER_AWS_SECRET_ACCESS_KEY"]

    configs := make([dynamic]ResticConfig, alloc)
    append(&configs, nas_config)
    append(&configs, cloud_config)
    return configs[:]
}

backup_filesystem_to :: proc(config: ResticConfig) {
    fmt.printfln("Backup to '%s' started", config.name)

    // Build args
    args := make([dynamic]string, context.temp_allocator)
    append(&args,
        "restic",
        "backup",
        "--files-from",
        "-",
        "--exclude-caches",
        "--tag",
        "macos",
    )
    for exclude in EXCLUDE_PATTERNS {
        append(&args, "--exclude")
        append(&args, exclude)
    }

    // Add dirs
    home_dir, home_dir_err := os.user_home_dir(context.temp_allocator)
    ensure(home_dir_err == nil)
    for dir in DIRS {
        abs_path, path_err := os.join_path([]string{home_dir, dir}, context.temp_allocator)
        ensure(path_err == nil)
        append(&args, abs_path)
    }

    // Build env
    env := []string{
        fmt.tprintf("HOME=%s", ENV["HOME"]),
        fmt.tprintf("PATH=%s", ENV["PATH"]),
        fmt.tprintf("RESTIC_REPOSITORY=%s", config.restic_repository),
        fmt.tprintf("RESTIC_PASSWORD=%s", config.restic_password),
        fmt.tprintf("AWS_ACCESS_KEY_ID=%s", config.aws_access_key_id),
        fmt.tprintf("AWS_SECRET_ACCESS_KEY=%s", config.aws_secret_access_key),
    }

    desc := os.Process_Desc{
        command = args[:],
        env = env,
        stdout = os.stdout,
        stderr = os.stderr,
    }

    process, process_err := os.process_start(desc)
    ensure(process_err == nil)

    state, wait_err := os.process_wait(process)
    ensure(wait_err == nil)
    if state.exit_code != 0 {
        fmt.eprintfln("^^ restic invocation failed ^^")
    }

    fmt.printfln("Backup to '%s' complete", config.name)
}

do_upgrade :: proc() {
    fmt.println("Starting macOS upgrades")

    environ, environ_err := os.environ(context.temp_allocator)
    ensure(environ_err == nil)

    desc := os.Process_Desc{
        command = []string{"brew", "upgrade"},
        env = environ,
        stdout = os.stdout,
        stderr = os.stderr,
    }

    process, process_err := os.process_start(desc)
    ensure(process_err == nil)

    state, wait_err := os.process_wait(process)
    ensure(wait_err == nil)
    if state.exit_code != 0 {
        fmt.eprintfln("^^ brew invocation failed ^^")
    }

    fmt.println("Finished macOS upgrades")
}

main :: proc() {
    ENV = make_env_map(context.temp_allocator)

    do_upgrade()

    configs := get_restic_configs(context.temp_allocator)
    for config in configs {
        backup_filesystem_to(config)
    }
}
