`timescale 1ns/1ps
package cpu21_mesh_pkg;
  // One bank of the striped CPU19 page. Each increment of a bank tag
  // moves 256 bytes in physical memory, preserving the home nibble.
  typedef logic [127:0] line_t;
  typedef logic [3:0] tag_t;
  typedef logic [3:0][1:0] ages_t;
  typedef struct packed {
    logic domain;
    logic [3:0] signature;
    tag_t tag;
    logic invalidate,add,upper;
    logic [15:0] mask;
    line_t data;
  } req_t;
  typedef struct packed {
    logic partitioned,ship;
    logic [2:0] quota0;
    logic [3:0] engines; // bit 0 stream, 1 stride, 2 temporal, 3 helper
    logic [7:0] version;
    logic [1:0][15:0] readable,normal;
  } config_t;
  typedef struct packed {
    logic valid,domain;
    logic [7:0] version;
    logic [63:0] address;
  } hint_t;
  typedef struct packed {
    logic valid,dirty,domain,reused,train,prefetched;
    logic [3:0] signature;
    tag_t tag;
  } meta_t;
  typedef struct packed {
    logic [31:0] accesses,hits,bypasses,writebacks,trained;
    logic [31:0] issued,installed,useful,late,unused,pollution;
    logic [31:0] canceled,duplicates,throttled,unsafe_hints;
  } pmu_t;
  typedef struct packed {
    logic valid,prefetch,hit,allocate,evict,writeback,training;
    logic useful,late,unused,pollution,issued,blocked,duplicate,unsafe_hint;
    logic [1:0] canceled,producer,way;
    tag_t tag,candidate,victim;
    line_t old_data;
  } event_t;
endpackage
