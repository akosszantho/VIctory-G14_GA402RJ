// Copied from whiteh4cker-tr/VIctory_sm86 @ f890cb5 (GPL-3.0), credit whiteh4cker-tr (4c099d2), voidopcode (vilocity 0f44a1706), KainanP, Xeltax, RyanCase94, CuteBooty.
// CTA (step E3): copied from the ClaudeTheftAuto unify tree's port, without its VICTORY_POOL_DISCARD bits; 2 MiB by default.
//! Physical pages from sections of at most `VICTORY_SECTION_MB` MiB. In this
//! tree unset means 2, `0` means no limit, and an unparsable value also means
//! no limit (one section for each request, as before the port).
//!
//! Port of vilocity 0f44a1706 (voidopcode), whose `xmem.rs` this tree's
//! matches; tests after KainanP ee8b92e14 and Xeltax a8c223149. The finding
//! and the cure are RyanCase94's and CuteBooty's (fxceless/victory-fork#1089,
//! #1274).
//!
//! The title asks for its 6.1 GiB of pages in one call and maps them a 64 KiB
//! page at a time: one section with views by the hundred thousand. Windows'
//! worker that rebuilds large pages trades a section's pages one at a time,
//! walks the section's views for each and holds the section's lock meanwhile,
//! which every map and unmap of the title's pages waits for. In sections of
//! 2 MiB the walks are short: this is the same mechanism as CTA's, kept
//! independent of `VICTORY_CTA_MEM`.
//!
//! Unlike the CTA source, each section here goes through this tree's
//! `create_physical_section`, so `VICTORY_FILE_PHYSICAL=1` backs every piece
//! with its own temporary file, and every piece is reported to the GPU side
//! with the same "has storage" test as the unsplit path. Splitting ends
//! `runs` at section boundaries, so a mapping over one is two views and a
//! DirectStorage destination over one is written run by run. Each section
//! keeps its own whole window and is closed when its last page goes.
//!
//! Renderer port 1 (`VICTORY_PORT_CONSTANTS=1`) needs the 32-bit heap's
//! pages to be one stretch of one section. With sections split they are not:
//! `arrange` warns and leaves them where they are, and the heap stays on the
//! copy path. The 2 MiB default reproduces CTA's measured remap improvement;
//! set `VICTORY_SECTION_MB=0` to keep the old single-section layout for that
//! port.

use super::*;

/// The most pages one section holds; `usize::MAX` for no limit (one section
/// for each request, as before).
pub(super) fn section_pages() -> usize {
    static PAGES: LazyLock<usize> = LazyLock::new(|| {
        // CTA: 2 MiB unless the switch says otherwise.
        let mb = std::env::var("VICTORY_SECTION_MB").ok();
        let pages = pages_per_section(Some(mb.as_deref().unwrap_or("2")));
        if pages != usize::MAX {
            tracing::info!(
                mb = pages * PAGE / MIB,
                pages,
                "physical pages: a request is made of sections of at most this many MiB (VICTORY_SECTION_MB)"
            );
        }
        pages
    });
    *PAGES
}

/// [`section_pages`] for a value of `VICTORY_SECTION_MB`: whole MiB. Unset,
/// `0`, negative, empty or otherwise unparsable: no limit. Whitespace around
/// a number is accepted.
pub(super) fn pages_per_section(mb: Option<&str>) -> usize {
    match mb
        .and_then(|mb| mb.trim().parse::<usize>().ok())
        .map_or(0, |mb| mb.saturating_mul(MIB / PAGE))
    {
        0 => usize::MAX,
        pages => pages,
    }
}

/// Makes `n` physical pages (`n > 0`) in sections of at most `per` pages each,
/// enters them in the page table and numbers them consecutively, as one
/// request's; the first page's number. The host's error, with nothing made
/// (the sections made so far close), if it refuses a section.
pub(super) fn allocate_physical(n: usize, per: usize, flags: u64) -> std::io::Result<usize> {
    if n.checked_mul(PAGE).is_none_or(|size| size == 0) {
        return Err(std::io::ErrorKind::InvalidInput.into());
    }
    let per = per.max(1);
    let mut sections: Vec<Arc<Section>> = Vec::with_capacity(n.div_ceil(per));
    let mut made = 0;
    while made < n {
        let pages = per.min(n - made);
        let size = pages * PAGE;
        // The same section maker as the unsplit path: pagefile-backed here,
        // file-backed under `VICTORY_FILE_PHYSICAL=1`, with its file kept by
        // the section and removed on drop.
        let Some((handle, backing)) = super::create_physical_section(size) else {
            // Read before the sections made so far close (`sections` drops).
            return Err(std::io::Error::last_os_error());
        };
        // The GPU side's in-place census: only a committed section can be
        // opened as a host heap. File-backed mappings have storage.
        let committed = super::on_wine() || backing.is_some();
        victory_gpu::title_memory_section(handle as usize, size as u64, committed);
        sections.push(Arc::new(Section {
            handle,
            pages,
            window: std::sync::OnceLock::new(),
            committed: (0..pages.div_ceil(64)).map(|_| AtomicU64::new(0)).collect(),
            backing,
        }));
        made += pages;
    }
    let file_backed = sections.iter().all(|s| s.backing.is_some());
    log_physical_allocation(n, flags, file_backed);
    let mut table = page_table_mut();
    let first = table.next_page;
    table.next_page += n * FRAMES;
    let mut number = first;
    for section in &sections {
        for index in 0..section.pages {
            let slice = Slice {
                section: section.clone(),
                index,
            };
            table.pages.insert(number, slice);
            number += FRAMES;
        }
    }
    // Title memory is touched without our locks: a fault there may wait for
    // a mapping call, which takes them.
    drop(table);
    Ok(first)
}

#[cfg(test)]
mod tests {
    use super::*;

    /// `n` pages of one new request, in sections of at most `per` pages.
    fn allocate_in(n: usize, per: usize) -> Vec<usize> {
        let first = allocate_physical(n, per, 0).expect("allocated");
        (0..n).map(|k| first + k * FRAMES).collect()
    }

    fn slices(pages: &[usize]) -> Vec<Slice> {
        let table = page_table();
        pages.iter().map(|p| table.pages[p].clone()).collect()
    }

    fn state(address: *const c_void) -> u32 {
        // SAFETY: plain data; zero is a valid value.
        let mut info: BasicInformation = unsafe { std::mem::zeroed() };
        // SAFETY: a pseudo handle needs no closing.
        let process = unsafe { GetCurrentProcess() };
        assert_eq!(XMemVirtualQuery(process, address, &mut info), 1);
        info.host.State
    }

    fn reserve(n: usize) -> *mut c_void {
        let kind = MEM_RESERVE | PAGES_64K;
        let at = XMemVirtualAlloc(std::ptr::null_mut(), n * PAGE, kind, 0, PAGE_READWRITE);
        assert!(!at.is_null());
        at
    }

    /// The title's views in `[p, p + n pages)`, in pages each.
    fn views_in(p: *mut c_void, n: usize) -> Vec<usize> {
        let start = p as usize;
        physical().views.range(start..start + n * PAGE).map(|(_, (len, _))| len / PAGE).collect()
    }

    #[test]
    fn section_sizes_come_from_the_switch() {
        for off in [None, Some(""), Some("0"), Some("two"), Some("-2")] {
            assert_eq!(pages_per_section(off), usize::MAX, "{off:?}");
        }
        assert_eq!(pages_per_section(Some("1")), 16);
        assert_eq!(pages_per_section(Some(" 2 ")), 32);
        assert!(allocate_physical(0, 32, 0).is_err());
    }

    /// (KainanP ee8b92e14) 33 pages: one section, or 2 MiB and one page;
    /// numbered as one request either way; written and mapped over the bound.
    #[test]
    fn sections_hold_at_most_the_pages_asked() {
        let runs_of = |pages: &[usize]| {
            runs(pages, 0, pages.len() * PAGE).map(|r| r.iter().map(|&(_, n)| n).collect::<Vec<_>>())
        };
        let whole = allocate_in(33, pages_per_section(None));
        let split = allocate_in(33, pages_per_section(Some("2")));
        assert_eq!(runs_of(&whole), Some(vec![33]));
        assert_eq!(runs_of(&split), Some(vec![32, 1]));
        for pages in [&whole, &split] {
            assert!(pages.windows(2).all(|p| p[1] == p[0] + FRAMES));
        }
        assert_eq!(XMemFreePhysicalPages(33, whole.as_ptr()), 1);

        // The last byte of the first section and the first of the second: no
        // window in place, but written all the same.
        let offset = 32 * PAGE - 1;
        assert!(page_window(&split, offset, 2).is_none());
        assert!(page_window(&split, offset, 1).is_some());
        assert!(write_physical(&split, offset, &[17, 29]));
        let mut first = View::map(&page_table().pages[&split[31]], 1).expect("mapped");
        let mut second = View::map(&page_table().pages[&split[32]], 1).expect("mapped");
        assert_eq!(first.bytes()[PAGE - 1], 17);
        assert_eq!(second.bytes()[0], 29);
        drop((first, second));

        // Mapped in one call, the pages show as one range (two views).
        let at = reserve(33);
        assert_eq!(XMemMapPhysicalPages(at, 33, split.as_ptr()), at);
        assert_eq!(views_in(at, 33), [32, 1]);
        // SAFETY: the 33 pages are mapped read-write.
        unsafe {
            assert_eq!(at.cast::<u8>().byte_add(offset).read(), 17);
            assert_eq!(at.cast::<u8>().byte_add(offset + 1).read(), 29);
            at.cast::<u8>().byte_add(33 * PAGE - 1).write(41);
        }
        let mut last = View::map(&page_table().pages[&split[32]], 1).expect("mapped");
        assert_eq!(last.bytes()[PAGE - 1], 41);
        drop(last);
        assert_eq!(XMemMapPhysicalPages(at, 33, std::ptr::null()), at);
        assert_eq!(state(at), MEM_RESERVE);
        assert_eq!(XMemFreePhysicalPages(33, split.as_ptr()), 1);
    }

    /// (vilocity 0f44a1706) 70 pages in 2 MiB: sections of 32, 32 and 6, each
    /// page its section's own slice; a DirectStorage-sized write over a
    /// section's end lands whole. When the pages go, every section closes.
    #[test]
    fn a_request_is_made_of_sections_of_two_mebibytes() {
        let pages = allocate_in(70, pages_per_section(Some("2")));
        let held = slices(&pages);
        let sized = |i: usize| if i < 64 { 32 } else { 6 };
        assert!(held.iter().enumerate().all(|(i, s)| s.index == i % 32 && s.section.pages == sized(i)));
        assert!(Arc::ptr_eq(&held[0].section, &held[31].section));
        assert!(!Arc::ptr_eq(&held[31].section, &held[32].section));
        let data: Vec<u8> = (0..3 * PAGE).map(|i| (i % 251) as u8).collect();
        assert!(page_window(&pages, 30 * PAGE + 7, 3 * PAGE).is_none());
        assert!(write_physical(&pages, 30 * PAGE + 7, &data));
        let seen: Vec<u8> = pages[30..34].iter().flat_map(|&p| {
            let mut view = View::map(&page_table().pages[&p], 1).expect("mapped");
            view.bytes().to_vec()
        }).collect();
        assert_eq!(&seen[7..7 + 3 * PAGE], &data[..]);
        let gone: Vec<std::sync::Weak<Section>> =
            [0, 32, 64].iter().map(|&i| Arc::downgrade(&held[i].section)).collect();
        drop(held);
        assert_eq!(XMemFreePhysicalPages(70, pages.as_ptr()), 1);
        assert!(gone.iter().all(|s| s.upgrade().is_none()), "every section closed");
    }
}
