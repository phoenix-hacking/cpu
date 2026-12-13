`timescale 1ns/1ps
package cpu14_scalable_pkg;
  localparam int SCALABLE_SOURCES=3;
  localparam int SCALABLE_CLUSTERS=2;
  localparam int SCALABLE_REPLICAS=2;
  localparam int SCALABLE_WRITE_PORTS=2;

  typedef enum logic[1:0] {MODE_CENTRAL,MODE_BANKED,MODE_CLUSTERED} delivery_mode_t;
  typedef struct packed {
    logic valid,busy;
    logic[63:0] token;
    logic cluster;
  } scalable_owner_t;
  typedef struct packed {
    logic used,fp;
    logic[7:0] physical;
    logic[63:0] generation;
    logic home;
  } scalable_source_t;
  typedef struct packed {
    logic valid;
    logic[63:0] token;
    logic cluster;
    scalable_source_t[SCALABLE_SOURCES-1:0] source;
  } scalable_consumer_t;
  typedef struct packed {
    logic valid,fp;
    logic[7:0] physical;
    logic[63:0] token;
    logic cluster;
    logic[63:0] value;
  } scalable_write_t;

  typedef enum logic[1:0] {ROUTE_PRF,ROUTE_BYPASS,ROUTE_CONSTANT} route_kind_t;
  // Every valid event describes the transfer at the following rising edge.
  // cycle is the pre-edge debug.cycles value; counters become visible afterward.
  typedef struct packed {
    logic valid;
    route_kind_t kind;
    logic[63:0] cycle,due_cycle,consumer_token;
    logic[1:0] source_index;
    logic fp;
    logic[7:0] physical;
    logic[63:0] generation;
    logic home,cluster;
    logic[7:0] bank;
    logic[1:0] replica;
    logic[63:0] value;
  } route_event_t;
  typedef enum logic[1:0] {WAIT_OWNER,WAIT_BANK,WAIT_REMOTE} fabric_wait_kind_t;
  typedef struct packed {
    logic valid;
    fabric_wait_kind_t kind;
    logic[63:0] cycle,consumer_token;
    logic[1:0] source_index;
    logic fp;
    logic[7:0] physical;
    logic[63:0] generation;
    logic home,cluster;
    logic[7:0] bank;
  } fabric_wait_event_t;
  typedef struct packed {
    logic valid,fp;
    logic[63:0] cycle,token;
    logic[7:0] physical,bank;
    logic cluster;
    logic[SCALABLE_REPLICAS-1:0] replicas;
    logic[63:0] value;
  } fabric_write_event_t;
  typedef struct packed {
    logic[63:0] cycles,prf_reads,bypass_launches,local_launches,remote_launches;
    logic[63:0] arrivals,cancellations,constant_captures;
    logic[63:0] bank_waits,remote_waits,owner_waits;
    logic[63:0] durable_writes,replica_writes;
    logic[15:0] pending_routes,captured_sources;
  } fabric_debug_t;
endpackage
