/* macOS packet loop for zapret2 nfqws2.
   Included into nfq2/nfqws.c by zapret2-macos.patch in place of the BSD divert loop.
   Outgoing packets are routed by pf (route-to) into a utun interface, read here,
   processed by the normal zapret2 engine, and sent to the wire through BPF (macsend.c). */

#include "macos_utun.h"

/* zapret2 master has --no-sandbox (params.no_sandbox), releases up to v1.0.8 do not.
   build-engine.sh defines Z2_HAS_NO_SANDBOX when the field exists. */
#ifdef Z2_HAS_NO_SANDBOX
#define Z2_NO_SANDBOX params.no_sandbox
#else
#define Z2_NO_SANDBOX false
#endif

static int utun_main(void)
{
	uint8_t frame[RECONSTRUCT_MAX_SIZE + 4] __attribute__((aligned));
	uint8_t mod[RECONSTRUCT_MAX_SIZE] __attribute__((aligned));
	char ifname[64] = {0};
	const char *physical_iface = getenv("ZAPRET_IFACE");
	unsigned int id = 0;
	int fd = -1, r, res = 1;
	FILE *Fpid = NULL;
	fd_set fdset;
	struct timeval tv;
	uint64_t bt, bt_next, dbt;

	if (*params.pidfile && !(Fpid = fopen(params.pidfile, "w")))
	{
		DLOG_PERROR("create pidfile");
		return 1;
	}

	if (params.intercept)
	{
		DLOG_CONDUP("opening macOS utun interface\n");
		fd = macos_utun_open(ifname, sizeof(ifname));
		if (fd < 0)
		{
			DLOG_PERROR("open utun");
			goto exiterr;
		}
		DLOG_CONDUP("utun interface: %s\n", ifname);
	}

	/* BPF needs the real interface and gateway; it is only used while intercepting */
	if (params.intercept && !Z2_NO_SANDBOX)
	{
		DLOG_CONDUP("initializing BPF sender on %s\n", physical_iface ? physical_iface : "?");
		if (!rawsend_preinit(false, false))
		{
			DLOG_PERROR("initialize BPF sender");
			goto exiterr;
		}
	}

	if (params.droproot && !droproot(params.uid, params.user, params.gid, params.gid_count))
		goto exiterr;
	print_id();
	if (params.droproot && !test_list_files())
		goto exiterr;
	if (!lua_test_init_script_files())
		goto exiterr;

	catch_signals();

	if (!params.intercept)
	{
		if (params.daemon) daemonize();
		if (!write_pidfile(&Fpid)) goto exiterr;
	}

	if (!lua_init())
		goto exiterr;

	do_fuzz();

	if (!params.intercept)
	{
		NoInterceptLoop();
		DLOG("no intercept quit\n");
		goto exitok;
	}
	else if (Z2_NO_SANDBOX)
		goto exitok;

	if (params.daemon) daemonize();
	if (!write_pidfile(&Fpid)) goto exiterr;

	for (bt = bt_next = 0;;)
	{
		if (bQuit)
		{
			DLOG_CONDUP("quit requested\n");
			goto exitok;
		}

		FD_ZERO(&fdset);
		FD_SET(fd, &fdset);
		if (params.timers)
		{
			if (!bt_next) bt_next = TimerPoolNext(params.timers, &params.timers_dirty);
			bt = boottime_ms();
			dbt = bt_next > bt ? bt_next - bt : 0;
			tv.tv_sec = (time_t)(dbt / 1000);
			tv.tv_usec = (suseconds_t)(dbt % 1000 * 1000);
			r = select(fd + 1, &fdset, NULL, NULL, &tv);
		}
		else
			r = select(fd + 1, &fdset, NULL, NULL, NULL);

		if (bQuit)
		{
			DLOG_CONDUP("quit requested\n");
			goto exitok;
		}
		if (r == -1)
		{
			if (errno == EINTR) continue;
			DLOG_PERROR("select");
			goto exiterr;
		}
		ReloadCheck();
		lua_do_gc();

		if (r > 0 && FD_ISSET(fd, &fdset))
		{
			ssize_t rd;
			while ((rd = read(fd, frame, sizeof(frame))) < 0 && errno == EINTR);
			if (rd < 0)
			{
				DLOG_PERROR("read utun");
				if (errno == ENOBUFS || errno == EAGAIN) continue;
				goto exiterr;
			}
			if (rd > 4)
			{
				/* utun prepends a 4-byte address family header */
				uint8_t *packet = frame + 4;
				size_t len = (size_t)rd - 4, modlen = sizeof(mod);
				uint8_t version = packet[0] >> 4;
				if (version == 4 || version == 6)
				{
					uint32_t mark = 0;
					uint8_t verdict;
					const uint8_t *out;
					size_t outlen;

					DLOG("\npacket: id=%u len=%zu ifout=%s (utun)\n", id, len, physical_iface ? physical_iface : "");
					verdict = processPacketData(&mark, "", physical_iface ? physical_iface : "", packet, len, mod, &modlen);
					switch (verdict & VERDICT_MASK)
					{
					case VERDICT_PASS:
					case VERDICT_MODIFY:
						if ((verdict & VERDICT_MASK) == VERDICT_MODIFY)
						{
							DLOG("packet: id=%u reinject modified len %zu => %zu\n", id, len, modlen);
							out = mod; outlen = modlen;
						}
						else
						{
							DLOG("packet: id=%u reinject unmodified\n", id);
							out = packet; outlen = len;
						}
						{
							struct sockaddr_storage dst;
							memset(&dst, 0, sizeof(dst));
							dst.ss_family = version == 4 ? AF_INET : AF_INET6;
							if (!rawsend((struct sockaddr *)&dst, mark, physical_iface, out, outlen))
								DLOG_PERROR("BPF reinject");
						}
						break;
					default:
						DLOG("packet: id=%u drop\n", id);
					}
					id++;
				}
			}
		}

		if (params.timers)
		{
			bt = boottime_ms();
			if (bt >= bt_next)
				bt_next = TimerPoolRun(&params.timers, &params.timers_dirty, bt);
			else if (params.timers_dirty)
				bt_next = 0;
		}
	}

exitok:
	res = 0;
exiterr:
	if (Fpid) fclose(Fpid);
	if (fd != -1) close(fd);
	lua_shutdown();
	rawsend_cleanup();
	return res;
}
