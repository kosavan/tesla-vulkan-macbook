/* SPDX-License-Identifier: MIT
 * Non-moving shader code allocator. One pool per hardware segment.
 * The device code lock covers allocation, BAR upload, publication and release.
 * All records have an immutable host copy: never read back through the BAR.
 */
#pragma once

#include <assert.h>
#include <stdint.h>
#include <stdlib.h>
#include <string.h>

struct tvk_code_entry {
   struct tvk_code_entry *next;
   uint32_t offset, size, stage, refs;
   uint8_t bytes[];
};

struct tvk_code_pool {
   struct tvk_code_entry *head;
   uint32_t used, peak;
   uint64_t hits, uploads;
};

enum tvk_code_result {
   TVK_CODE_NEW, TVK_CODE_SHARED, TVK_CODE_FULL, TVK_CODE_OOM
};

static inline uint32_t
tvk_code_span(uint32_t size)
{
   return (size + 63u) & ~63u;
}

/* Sorted active ranges make holes implicit. On the last release no allocation
 * can fail, and adjacent holes immediately become a single range. The callback
 * rewrites absolute jump targets for a trial offset, using the original
 * relocation table (including on disk cache hits).
 */
static inline enum tvk_code_result
tvk_code_take(struct tvk_code_pool *pool, uint32_t capacity, uint32_t stage,
              void *bytes, uint32_t size, void (*relocate)(void *, uint32_t),
              void *ctx, struct tvk_code_entry **out)
{
   *out = NULL;
   if (!size || size > capacity || size > UINT32_MAX - 63u)
      return TVK_CODE_FULL;

   const uint32_t span = tvk_code_span(size);
   struct tvk_code_entry **slot = NULL;
   uint32_t cursor = 0, base = 0, best = UINT32_MAX;
   for (struct tvk_code_entry **link = &pool->head; ; link = &(*link)->next) {
      struct tvk_code_entry *e = *link;
      uint32_t end = e ? e->offset : capacity;
      assert(cursor <= end);
      uint32_t gap = end - cursor;
      if (span <= gap && (!slot || gap < best)) {
         slot = link;
         best = gap;
         base = cursor;
      }
      if (!e)
         break;
      cursor = e->offset + tvk_code_span(e->size);
      if (e->stage != stage || e->size != size || e->refs == UINT32_MAX)
         continue;
      if (relocate)
         relocate(ctx, e->offset);
      if (memcmp(e->bytes, bytes, size) == 0) {
         e->refs++;
         pool->hits++;
         *out = e;
         return TVK_CODE_SHARED;
      }
   }
   if (!slot)
      return TVK_CODE_FULL;
   struct tvk_code_entry *e = malloc(sizeof(*e) + (size_t)size);
   if (!e)
      return TVK_CODE_OOM;
   if (relocate)
      relocate(ctx, base);
   *e = (struct tvk_code_entry){
      .next = *slot, .offset = base, .size = size, .stage = stage, .refs = 1,
   };
   memcpy(e->bytes, bytes, size);
   *slot = e;
   *out = e;
   pool->used += span;
   if (pool->peak < pool->used)
      pool->peak = pool->used;
   pool->uploads++;
   return TVK_CODE_NEW;
}

static inline void
tvk_code_drop(struct tvk_code_pool *pool, struct tvk_code_entry *e)
{
   assert(e && e->refs);
   if (--e->refs)
      return;
   struct tvk_code_entry **link = &pool->head;
   while (*link != e) {
      assert(*link);
      link = &(*link)->next;
   }
   *link = e->next;
   pool->used -= tvk_code_span(e->size);
   free(e);
}
