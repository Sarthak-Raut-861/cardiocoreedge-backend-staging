#ifndef CARDIOCORE_RING_BUFFER_H
#define CARDIOCORE_RING_BUFFER_H

#include <stddef.h>
#include <stdint.h>

#if defined(__cplusplus)
#include <atomic>
#endif

namespace cardiocore {

/**
 * Lock-free Single-Producer / Single-Consumer (SPSC) ring buffer.
 * Capacity MUST be a power of two.
 * Safe across two FreeRTOS tasks (e.g. ECG acquisition producer -> BLE consumer)
 * without disabling interrupts or allocating heap memory.
 */
template <typename T, size_t Capacity>
class SpscRingBuffer {
  static_assert((Capacity & (Capacity - 1)) == 0 && Capacity >= 2,
                "SpscRingBuffer capacity must be a power of two >= 2");

public:
  SpscRingBuffer()
      : head_(0),
        tail_(0),
        overflow_count_(0),
        dropped_count_(0),
        total_pushed_(0) {}

  void reset() {
    head_.store(0, std::memory_order_relaxed);
    tail_.store(0, std::memory_order_relaxed);
    overflow_count_.store(0, std::memory_order_relaxed);
    dropped_count_.store(0, std::memory_order_relaxed);
    total_pushed_.store(0, std::memory_order_relaxed);
  }

  // Producer-only push. On overflow, rejects the incoming sample so the
  // consumer's in-flight oldest batch remains intact and increments diagnostics.
  bool push(const T& item) {
    const size_t head = head_.load(std::memory_order_relaxed);
    const size_t tail = tail_.load(std::memory_order_acquire);
    const size_t next_head = (head + 1U) & MASK;

    if (next_head == tail) {
      overflow_count_.fetch_add(1U, std::memory_order_relaxed);
      dropped_count_.fetch_add(1U, std::memory_order_relaxed);
      return false;
    }

    buffer_[head] = item;
    head_.store(next_head, std::memory_order_release);
    total_pushed_.fetch_add(1U, std::memory_order_relaxed);
    return true;
  }

  // Consumer-only single pop.
  bool pop(T& out) {
    const size_t tail = tail_.load(std::memory_order_relaxed);
    const size_t head = head_.load(std::memory_order_acquire);
    if (tail == head) {
      return false;
    }

    out = buffer_[tail];
    tail_.store((tail + 1U) & MASK, std::memory_order_release);
    return true;
  }

  // Consumer-only batch pop. Pops exactly `count` items only if available.
  size_t popBatch(T* out, size_t count) {
    if (out == nullptr || count == 0 || available() < count) {
      return 0;
    }
    for (size_t i = 0; i < count; ++i) {
      pop(out[i]);
    }
    return count;
  }

  size_t available() const {
    const size_t head = head_.load(std::memory_order_acquire);
    const size_t tail = tail_.load(std::memory_order_acquire);
    return (head - tail) & MASK;
  }

  size_t capacity() const {
    return Capacity - 1U;
  }

  uint32_t overflowCount() const {
    return overflow_count_.load(std::memory_order_relaxed);
  }

  uint32_t droppedCount() const {
    return dropped_count_.load(std::memory_order_relaxed);
  }

  uint32_t totalPushed() const {
    return total_pushed_.load(std::memory_order_relaxed);
  }

private:
  static constexpr size_t MASK = Capacity - 1U;

  T buffer_[Capacity];
  std::atomic<size_t> head_;
  std::atomic<size_t> tail_;
  std::atomic<uint32_t> overflow_count_;
  std::atomic<uint32_t> dropped_count_;
  std::atomic<uint32_t> total_pushed_;
};

} // namespace cardiocore

#endif // CARDIOCORE_RING_BUFFER_H
