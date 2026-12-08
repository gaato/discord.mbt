///|
/// A lightweight TCP coordinator shared by multiple bot processes.
pub struct Coordinator {
  priv address : String
  priv runner : Ref[@async.TaskGroup?]
}

///|
priv struct CoordinatorState {
  identify : @queue.InMemoryQueue
  limiter : @limits.WindowLimiter
  cooldown : @cooldown.InMemoryCooldownStore
  owners : Map[String, BucketOwner]
  next_connection_id : Ref[Int32]
  // Prefixes every lease, so a lease from before a restart never names one
  // granted by this process.
  instance : String
  next_lease_id : Ref[Int32]
}

///|
priv struct ConnectionState {
  id : Int32
  held_buckets : Ref[Map[String, String]]
}

///|
priv struct BucketOwner {
  connection : ConnectionState
  lease : String
  admission : @runtime.Admission
}

///|
/// Start a JSON-lines coordinator in `group`.
///
/// Use port zero in `addr` to let the OS choose a free port, then pass
/// `coordinator.addr()` to remote clients.
pub async fn Coordinator::serve(
  group : @async.TaskGroup,
  addr~ : String,
  max_concurrency~ : Int32 = 1,
  identify_spacing_ms~ : Int32 = 5250,
  global_limit~ : Int32 = 50,
) -> Coordinator {
  if max_concurrency <= 0 {
    raise CoordinatorError::InvalidConfig(
      message="max_concurrency must be positive",
    )
  }
  if identify_spacing_ms < 0 {
    raise CoordinatorError::InvalidConfig(
      message="identify_spacing_ms must not be negative",
    )
  }
  if global_limit <= 0 {
    raise CoordinatorError::InvalidConfig(
      message="global_limit must be positive",
    )
  }
  let instance = coordinator_instance_id(@env.rand(16))
  let server = @socket.TcpServer(@socket.Addr::parse(addr), reuse_addr=true)
  let state = CoordinatorState::{
    identify: InMemoryQueue(max_concurrency~, spacing_ms=identify_spacing_ms),
    limiter: @ratelimit.rate_limiter(global_limit~),
    cooldown: @cooldown.InMemoryCooldownStore(),
    owners: Map([]),
    next_connection_id: Ref(0),
    instance,
    next_lease_id: Ref(0),
  }
  let runner : Ref[@async.TaskGroup?] = Ref(None)
  let started = @async.Semaphore(1, initial_value=0)
  group.spawn_bg(allow_failure=true, () => {
    @async.with_task_group(inner => {
      runner.val = Some(inner)
      started.release()
      inner.spawn_bg(() => {
        server.run_forever(allow_failure=true, conn => {
          // A client host that dies holding a bucket never sends EOF; only
          // probing lets cleanup release the bucket for everyone else.
          keep_alive(conn)
          serve_connection(conn, state)
        })
      })
    })
  })
  started.acquire()
  { address: server.local_addr().to_string(), runner, }
}

///|
/// 128 bits of platform entropy, so no two coordinator processes share a
/// prefix. Without entropy there is nothing that tells two processes apart,
/// so the coordinator refuses to start rather than risk reusing leases.
fn coordinator_instance_id(entropy : Bytes?) -> String raise CoordinatorError {
  guard entropy is Some(bytes) && bytes.length() == 16 else {
    raise CoordinatorError::InvalidConfig(
      message="platform entropy is unavailable; coordinator leases need a unique instance id",
    )
  }
  let id = StringBuilder()
  for byte in bytes {
    let digit = byte.to_int()
    id.write_char("0123456789abcdef"[digit >> 4].unsafe_to_char())
    id.write_char("0123456789abcdef"[digit & 15].unsafe_to_char())
  }
  id.to_string()
}

///|
/// Return the actual listening address, including an OS-assigned port.
pub fn Coordinator::addr(self : Coordinator) -> String {
  self.address
}

///|
/// Stop accepting clients and close active coordinator connections.
///
/// Shutdown cancels the internal task group; cancellation wakes every
/// connection handler, and `run_forever` then closes each client socket and
/// the listener itself (its documented contract forbids closing them here).
pub async fn Coordinator::close(self : Coordinator) -> Unit noraise {
  if self.runner.val is Some(inner) {
    inner.return_immediately()
  }
}

///|
async fn serve_connection(conn : @socket.Tcp, state : CoordinatorState) -> Unit {
  let connection = ConnectionState::{
    id: state.next_connection_id.val,
    held_buckets: Ref(Map([])),
  }
  state.next_connection_id.val += 1
  defer @async.protect_from_cancel(() => {
    cleanup_connection(state, connection) catch {
      _ => ()
    }
  })
  let reader = LineReader::new()
  for ;; {
    let line = match reader.next(chunk => conn.read_into(chunk.mut_view())) {
      Line(line) => line
      Ended => return
      TooLong => {
        // The stream cannot be resynchronized; answer and hang up.
        conn.write(
          @utf8.encode(
            error_response("request line longer than \{MAX_LINE_BYTES} bytes").stringify() +
            "\n",
          ),
        )
        return
      }
    }
    let response = try
      dispatch_request(@json.parse(line), state, connection)
    catch {
      error if @async.is_being_cancelled() => raise error
      error => error_response("invalid request: \{error}")
    } noraise {
      response => response
    }
    conn.write(@utf8.encode(response.stringify() + "\n"))
  }
}

///|
async fn cleanup_connection(
  state : CoordinatorState,
  connection : ConnectionState,
) -> Unit {
  let held = [ for bucket, _lease in connection.held_buckets.val => bucket ]
  for bucket in held {
    if state.owners.get(bucket) is Some(owner) &&
      owner.connection.id == connection.id {
      state.owners.remove(bucket)
      state.limiter.release(
        owner.admission,
        status=0,
        headers=@http.Headers::empty(),
      )
    }
    connection.held_buckets.val.remove(bucket)
  }
}

///|
async fn dispatch_request(
  request : Json,
  state : CoordinatorState,
  connection : ConnectionState,
) -> Json {
  let request = match parse_request(request) {
    Ok(request) => request
    Err(message) => return error_response(message)
  }
  match request {
    Ping => ok_response()
    CooldownAcquire(key~, window_ms~) =>
      cooldown_response(state.cooldown.try_acquire(key, window_ms~))
    IdentifyAcquire(shard_id~) => {
      state.identify.wait_for_identify(shard_id)
      ok_response()
    }
    HttpAcquire(bucket~, global_exempt~) => {
      let admission = state.limiter.acquire(bucket, global_exempt~)
      let lease = "\{state.instance}-\{state.next_lease_id.val}"
      state.next_lease_id.val += 1
      state.owners[bucket] = BucketOwner::{ connection, lease, admission, }
      connection.held_buckets.val[bucket] = lease
      { "ok": true, "lease": lease }
    }
    HttpRelease(bucket~, lease~, status~, headers~) => {
      if state.owners.get(bucket) is Some(owner) && owner.lease == lease {
        state.limiter.release(owner.admission, status~, headers~)
        owner.connection.held_buckets.val.remove(bucket)
        state.owners.remove(bucket)
      }
      ok_response()
    }
  }
}
