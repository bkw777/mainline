using l_misc;

// TODO cleanup the 13 slightly different ways to exec()

namespace l_exec {
	public bool uri_open(string s) {
		bool r = true;
		try { AppInfo.launch_default_for_uri(s,null); }
		catch (Error e) { r = false; vprint(_("Unable to launch")+" "+s,1,stderr); }
		return r;
	}

	// blocking exec
	public int exec_sync(string cmd, out string? std_out = null, out string? std_err = null) {
		vprint("exec_sync("+cmd+")",3);
		//if (App.no_mode) return 0;
		int r = 0;
		int ws = 0;
		try {
			Process.spawn_command_line_sync(cmd, out std_out, out std_err, out ws);
			r = Process.if_exited(ws) ? Process.exit_status(ws) : 1;
		}
		catch (Error e) { r = 1; vprint(e.message,1,stderr); } // SpawnError, or ShellError if cmd doesn't parse
		return r;
	}

	// non-blocking exec
	public void exec_async(string cmd) {
		vprint("exec_async("+cmd+")",3);
		//if (App.no_mode) return;
		try { Process.spawn_command_line_async(cmd); }
		catch (SpawnError e) { vprint(e.message,1,stderr); }
	}

	public int posix_system(string cmd) {
		int r = Posix.system(cmd);
		if (r == -1) return 1;
		if (Process.if_exited(r)) return Process.exit_status(r);
		if (Process.if_signaled(r)) return 128 + Process.term_sig(r);
		return 1;
	}

	public abstract class AsyncTask : GLib.Object {

		protected Pid child_pid;
		int stdin_fd;
		int stdout_fd;
		DataInputStream stdout_s;

		public string[] spawn_args = {};
		public string stdin_data = "";
		public int prg_count = 0;
		public bool is_running = false;

		// davmonk@github(claude)
		// status_line is written from within a thread and read by external pollers
		// get/set so both sides go through a lock and readers get their own copies
		string _status_line = "";
		public string status_line {
			owned get { lock (_status_line) { return _status_line; } }
			set { lock (_status_line) { _status_line = value; } }
		}

		protected AsyncTask() {
		}

		public bool begin() {
			is_running = true;
			status_line = "";
			prg_count = 0;

			if (Main.VERBOSE>2) {
				vprint("AsyncTask.begin()");
				vprint("spawn_args: "+string.joinv(" ",spawn_args));
				vprint("stdin_data: ---begin---\n"+stdin_data+"\nstdin_data: ---end---");
			}

			// This is set up to detect both process-ended and process-failed-to-start
			// by read_stdout() failing to read, so this only works for commands that open stdout.
			// No SpawnFlags.DO_NOT_REAP_CHILD, no ChildWatch.add(), no Close_pid().
			// Do not try to add any of those without adding all three.
			// (Either take over all responsibility, or don't touch child_pid at all)

			try {
				Process.spawn_async_with_pipes(
					null,          // working dir
					spawn_args,    // argv
					null,          // environment
					SpawnFlags.SEARCH_PATH,
					null,          // child_setup()
					out child_pid, // not used by us but must exist
					out stdin_fd,
					out stdout_fd,
					null           //out stderr_fd
					);

				// read stdout
				stdout_s = new DataInputStream(new UnixInputStream(stdout_fd,true));
				stdout_s.newline_type = DataStreamNewlineType.ANY;
				new Thread<bool>(null,read_stdout);

				// write stdin
				FileStream stdin_pipe = FileStream.fdopen(stdin_fd,"w");
				stdin_pipe.puts(stdin_data);

			}
			catch (Error e) {
				is_running = false;
				vprint(e.message,1,stderr);
			}

			return is_running;
		}

		bool read_stdout() {
			string? l = "";
			while (l!=null) {
				try { l = stdout_s.read_line(null); }
				catch (Error e) { vprint(e.message,1,stderr); }
				process_line(l);
			}
			is_running = false;
			return true;
		}

		protected abstract void process_line(string? line);

	}

}
