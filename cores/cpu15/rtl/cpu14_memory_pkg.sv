`timescale 1ns/1ps
package cpu14_memory_pkg;
  // Events describe accepted transfers. Address means VA for address/translation
  // admission and PA for a cache transfer. Store data remains unshifted here.
  typedef enum logic[2:0] {
    MEMORY_ADDRESS, MEMORY_STORE_DATA, MEMORY_TRANSLATION_ENQUEUE,
    MEMORY_TRANSLATION_ACCEPT, MEMORY_CACHE_ACCEPT
  } memory_stage_t;
  typedef struct packed {
    logic valid,owner_live,store,fp;
    memory_stage_t kind;
    logic[15:0] slot,lane;
    logic[63:0] token,address,value,source_token;
  } stage_event_t;
  typedef struct packed {
    logic[63:0] admitted,released;
    logic[63:0] agu_accepted,store_data_accepted;
    logic[63:0] translation_enqueued,translation_accepted,orphan_translations;
    logic[63:0] cache_accepted;
    logic[63:0] lsq_full_cycles,agu_contention_cycles,store_data_contention_cycles;
    logic[63:0] translation_full_cycles,translation_service_stall_cycles,cache_stall_cycles;
    logic[15:0] lsq_occupancy,lsq_max_occupancy;
    logic[15:0] translation_occupancy,translation_max_occupancy;
    logic[15:0] ready_addresses,ready_store_data,unadmitted;
    logic lsq_full,agu_limited,store_data_limited;
    logic translation_full,translation_service_stall,cache_stall;
  } capacity_debug_t;
endpackage
