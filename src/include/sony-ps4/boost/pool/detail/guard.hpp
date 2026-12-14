
#ifndef BOOST_POOL_GUARD_HPP
#define BOOST_POOL_GUARD_HPP


namespace boost {

namespace details {
namespace pool {

template <typename Mutex>
class guard
{
  private:
    Mutex & mtx;

    guard(const guard &);
    void operator=(const guard &);

  public:
    explicit guard(Mutex & nmtx)
    :mtx(nmtx)
    {
			mtx.lock();
		}

    ~guard()
    {
			mtx.unlock();
		}
};

}
}

}

#endif
