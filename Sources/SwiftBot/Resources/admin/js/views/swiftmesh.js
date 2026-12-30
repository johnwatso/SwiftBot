// SwiftMesh cluster view module: topology map, node rows, Ruru ownership, handover test, and lifecycle-managed polling.

    function meshStatusColor(status) {
      const normalized = String(status || '').toLowerCase();
      if (normalized === 'healthy') return '#45e38b';
      if (normalized === 'degraded') return '#ffca57';
      return '#ff7171';
    }

    // The SF Symbols the Mac app offers for nodes, drawn with the nearest
    // Lucide icon. An unknown symbol falls back to auto-detect.
    const MESH_ICON_SYMBOLS = {
      laptopcomputer: 'laptop',
      macbook: 'laptop',
      desktopcomputer: 'monitor',
      macmini: 'hard-drive',
      macstudio: 'box',
      'macpro.gen3': 'pc-case',
      'server.rack': 'server'
    };

    function meshNodeIcon(node) {
      return MESH_ICON_SYMBOLS[node.iconOverride] || meshHardwareIcon(node.hardwareModel);
    }

    function meshHardwareIcon(hardwareModel) {
      const value = String(hardwareModel || '').toLowerCase();
      if (value.startsWith('macbook')) return 'laptop';
      if (value.startsWith('macmini') || value.startsWith('macstudio') || value.startsWith('macpro') || value.startsWith('imac') || value.startsWith('mac')) {
        return 'server';
      }
      return 'cpu';
    }

    // Cluster map: the Primary on the left, the other nodes stacked on the
    // right, joined by quiet curves (solid when healthy, dashed when not).
    // Laid out with CSS so it fits any width; the curves are redrawn from
    // the cards' positions whenever the map resizes.
    let meshMapObserver = null;
    const MESH_WITNESS_STATUS = {
      ready: { label: 'Ready', status: 'healthy' },
      recovering: { label: 'Recovering', status: 'degraded' },
      unreachable: { label: 'Unreachable', status: 'disconnected' },
      checking: { label: 'Checking', status: '' }
    };
    function meshWitnessCard(witness) {
      const state = MESH_WITNESS_STATUS[witness.health] || MESH_WITNESS_STATUS.checking;
      const label = witness.leaseHeld && witness.health === 'ready' ? 'Lease held' : state.label;
      return `
          <article class="mesh-node mesh-witness${state.status === 'disconnected' ? ' is-off' : ''}" style="--role:#ff9f0a;" title="Ruru at ${escapeHTML(witness.host)}">
            <div class="mesh-node-header">
              <span class="mesh-node-icon"><i class="lucide" data-lucide="shield-check"></i></span>
              <span class="mesh-node-name">Ruru</span>
              <span class="mesh-node-role">Ownership</span>
            </div>
            <div class="mesh-node-sub">
              <span class="mesh-status-dot" style="background:${state.status ? meshStatusColor(state.status) : 'var(--muted)'};"></span>
              <span>${escapeHTML(label)}</span><span>·</span><span>${escapeHTML(witness.host)}</span>
            </div>
          </article>`;
    }

    function renderSwiftMeshClusterMap(container, nodes, witness) {
      if (!container) return;
      const all = nodes || [];
      const leader = all.find(node => String(node.role || '').toLowerCase() === 'leader');
      if (!leader) {
        container.innerHTML = '<p class="ub-row-desc">Primary absent from this local view. Check ownership in Ruru.</p>';
        return;
      }
      const others = all.filter(node => node !== leader);
      const card = (node, isLeader) => {
        const status = String(node.status || 'disconnected').toLowerCase();
        return `
          <article class="mesh-node${isLeader ? ' leader' : ''}${status === 'disconnected' ? ' is-off' : ''}" data-node-id="${escapeHTML(node.id)}" style="--role:${meshRoleColor(node.role)};">
            <div class="mesh-node-header">
              <span class="mesh-node-icon"><i class="lucide" data-lucide="${meshNodeIcon(node)}"></i></span>
              <span class="mesh-node-name">${escapeHTML(node.displayName || node.hostname || 'Node')}</span>
              <span class="mesh-node-role">${escapeHTML(meshNodeRoleLabel(node.role))}</span>
            </div>
            <div class="mesh-node-sub">
              <span class="mesh-status-dot" style="background:${meshStatusColor(status)};"></span>
              <span>${escapeHTML(status.charAt(0).toUpperCase() + status.slice(1))}</span>
              ${typeof node.latencyMs === 'number' ? `<span>·</span><span>${Math.round(node.latencyMs)} ms</span>` : ''}
            </div>
          </article>`;
      };
      container.innerHTML = `
        <svg class="mesh-map-svg" aria-hidden="true"></svg>
        <div class="mesh-map-layout${others.length ? '' : ' is-solo'}">
          <div class="mesh-map-col mesh-map-primary">${witness ? meshWitnessCard(witness) : ''}${card(leader, true)}</div>
          ${others.length ? `<div class="mesh-map-col mesh-map-others">${others.map(node => card(node, false)).join('')}</div>` : ''}
        </div>`;

      const svg = container.querySelector('svg');
      const draw = () => {
        const box = container.getBoundingClientRect();
        if (!box.width) return;
        svg.setAttribute('viewBox', `0 0 ${box.width} ${box.height}`);
        const primary = container.querySelector('.mesh-node.leader');
        if (!primary || !svg.isConnected) return;
        const from = primary.getBoundingClientRect();
        // Narrow screens stack the nodes under the Primary; curves then run downwards.
        const firstOther = container.querySelector('.mesh-map-others .mesh-node')?.getBoundingClientRect();
        const stacked = firstOther && firstOther.top >= from.bottom;
        // Links run centre to centre, under the cards, so the packet slips
        // behind each server at the ends of its trip.
        const x1 = from.left + from.width / 2 - box.left;
        const y1 = from.top + from.height / 2 - box.top;
        const leaderEdge = from.right - box.left;
        const calm = prefersReducedMotion();
        // Ruru → Primary: solid while this Mac holds the lease, dashed otherwise.
        const ruru = container.querySelector('.mesh-node.mesh-witness')?.getBoundingClientRect();
        const witnessLink = ruru && witness
          ? `<path class="mesh-link${witness.leaseHeld ? '' : ' is-off'}" d="M ${x1} ${ruru.bottom - box.top} L ${x1} ${from.top - box.top}" style="stroke:${witness.leaseHeld ? meshRoleColor('leader') : 'var(--muted)'}"/>`
          : '';
        svg.innerHTML = witnessLink + others.map((node, index) => {
          const el = container.querySelector(`.mesh-node[data-node-id="${CSS.escape(node.id)}"]`);
          if (!el) return '';
          const to = el.getBoundingClientRect();
          const status = String(node.status || '').toLowerCase();
          const x2 = to.left + to.width / 2 - box.left;
          const y2 = to.top + to.height / 2 - box.top;
          let d;
          if (stacked) {
            // Down from the Primary, then across into the card.
            d = `M ${x1} ${y1} C ${x1} ${y2}, ${x1} ${y2}, ${x2} ${y2}`;
          } else {
            const gapStart = leaderEdge;
            const gapEnd = to.left - box.left;
            const bend = Math.max(24, (gapEnd - gapStart) / 2);
            d = `M ${x1} ${y1} L ${gapStart} ${y1} C ${gapStart + bend} ${y1}, ${gapEnd - bend} ${y2}, ${gapEnd} ${y2} L ${x2} ${y2}`;
          }
          // Healthy links fade from the Primary's green into the node's own
          // colour; anything else shows its status colour.
          const healthy = status === 'healthy';
          const color = healthy ? meshRoleColor(node.role) : meshStatusColor(status);
          const id = `meshLink${index}`;
          const stroke = healthy ? `url(#${id}Fade)` : color;
          const fade = healthy ? `<defs><linearGradient id="${id}Fade" gradientUnits="userSpaceOnUse" x1="${x1}" y1="${y1}" x2="${x2}" y2="${y2}">
              <stop offset="0" stop-color="${meshRoleColor('leader')}"/><stop offset="1" stop-color="${color}"/></linearGradient></defs>` : '';
          const link = `${fade}<path id="${id}" class="mesh-link${status === 'disconnected' ? ' is-off' : ''}" d="${d}" stroke="${stroke}"/>`;
          return link;
        }).join('');

        // Packets: a burst of three from the Primary to the node, a pause,
        // then a burst back. They only move through the visible gap between
        // the cards and wait just inside a card between bursts.
        if (!calm) {
          const leaderBox = from;
          const inside = (pt, r) => pt.x > r.left - box.left + 6 && pt.x < r.right - box.left - 6 && pt.y > r.top - box.top + 6 && pt.y < r.bottom - box.top - 6;
          let packets = '';
          others.forEach((node, index) => {
            if (String(node.status || '').toLowerCase() === 'disconnected') return;
            const path = svg.querySelector(`#meshLink${index}`);
            const el = container.querySelector(`.mesh-node[data-node-id="${CSS.escape(node.id)}"]`);
            if (!path || !el) return;
            const nodeBox = el.getBoundingClientRect();
            const total = path.getTotalLength();
            if (!total) return;
            // Where the path leaves the Primary's card and enters the node's.
            let start = 0;
            let finish = 1;
            const steps = 160;
            for (let i = 0; i <= steps; i++) {
              if (!inside(path.getPointAtLength(total * i / steps), leaderBox)) { start = Math.max(0, (i - 1) / steps); break; }
            }
            for (let i = steps; i >= 0; i--) {
              if (!inside(path.getPointAtLength(total * i / steps), nodeBox)) { finish = Math.min(1, (i + 1) / steps); break; }
            }
            const color = String(node.status || '').toLowerCase() === 'healthy' ? meshRoleColor(node.role) : meshStatusColor(node.status);
            const busy = Number(node.jobsActive) > 0;
            const travel = 2.6;          // seconds to cross the gap
            const spacing = 0.5;         // between dots in a burst
            const half = busy ? 4.5 : 5.5; // out burst, pause; then back
            const cycle = half * 2;
            const lead = (index * 1.3) % cycle;
            for (let dot = 0; dot < 3; dot++) {
              const o = dot * spacing + 0.01;
              const times = [0, o, o + travel, half + o, half + o + travel, cycle].map(t => (t / cycle).toFixed(4));
              const points = [start, start, finish, finish, start, start].map(v => v.toFixed(4));
              packets += `
                <circle class="mesh-packet" r="2.6" fill="${color}" style="color:${color}">
                  <animateMotion dur="${cycle}s" begin="${lead}s" repeatCount="indefinite" calcMode="linear" keyPoints="${points.join(';')}" keyTimes="${times.join(';')}"><mpath href="#meshLink${index}"/></animateMotion>
                </circle>`;
            }
          });
          svg.insertAdjacentHTML('beforeend', packets);
        }
        // Keep packets on the same beat across redraws (resizes, the 10 s
        // refresh) instead of restarting them.
        if (typeof svg.setCurrentTime === 'function') svg.setCurrentTime((Date.now() / 1000) % 3600);
      };
      meshMapObserver?.disconnect();
      meshMapObserver = new ResizeObserver(draw);
      meshMapObserver.observe(container);
      draw();
    }

    // Primary green, Fail Over neon purple, Worker blue.
    function meshRoleColor(role) {
      switch (String(role || '').toLowerCase()) {
        case 'leader': return '#30d158';
        case 'standby': return '#bf5af2';
        default: return '#0a84ff';
      }
    }

    function meshModeLabel(mode) {
      switch (String(mode || '').toLowerCase()) {
        case 'leader': return 'Primary';
        case 'standby': return 'Standby';
        case 'worker': return 'Worker';
        default: return 'Standalone';
      }
    }

    function meshAverageLatency(nodes) {
      const samples = (nodes || [])
        .map(node => node.latencyMs)
        .filter(value => typeof value === 'number' && Number.isFinite(value));
      if (!samples.length) return { value: '—', subtitle: 'No samples' };
      const avg = Math.round(samples.reduce((sum, value) => sum + value, 0) / samples.length);
      const min = Math.round(Math.min(...samples));
      const max = Math.round(Math.max(...samples));
      return { value: `${avg} ms`, subtitle: `min ${min} · max ${max} ms` };
    }

    function meshNodeRoleLabel(role) {
      switch (String(role || '').toLowerCase()) {
        case 'leader': return 'Primary';
        case 'standby': return 'Standby';
        default: return 'Worker';
      }
    }

    // ---- SwiftMesh page ----
    // Reads /api/swiftmesh (the native SwiftMesh view's state) and refreshes
    // every 10 seconds while open, like the native view's polling.
    let swiftMeshData = null;
    let swiftMeshRuruTimer = null;
    let swiftMeshDiagnosticsOpen = false;

    function openBackupPairing() {
      showModal('Add Backup', `
        <p class="ub-help" data-join-field>On the backup Mac, choose <strong>Join as Backup</strong>. Copy its request here and type the check from that Mac.</p>
        <div data-join-field><label class="mesh-field"><span class="field-label">Backup request</span><input class="field-input" id="meshJoinRequest" maxlength="2048" autocomplete="off" spellcheck="false"></label></div>
        <div data-join-field><label class="mesh-field"><span class="field-label">Request check</span><input class="field-input" id="meshJoinCheck" maxlength="10" autocomplete="off" spellcheck="false"></label></div>
        <div data-join-field><label class="mesh-field"><span class="field-label">Ruru code</span><input class="field-input" id="meshJoinCode" maxlength="12" placeholder="7KQ4-M2XP" autocomplete="off" spellcheck="false"></label></div>
        <p class="ub-help" data-join-field>In Ruru, create a code for this service. Only the operator needs access to Ruru.</p>
        <div id="meshJoinStatus" role="status" hidden></div>
        <div id="meshJoinResult" hidden><label class="mesh-field"><span class="field-label">Encrypted reply</span><input id="meshJoinReply" class="field-input" readonly autocomplete="off"></label></div>`, `
        <button class="secondary-action" type="button" data-action="hideModal">Close</button>
        <button id="meshJoinCancel" class="secondary-action" type="button" hidden>Cancel Request</button>
        <button id="meshJoinSubmit" class="primary-action" type="button" disabled>Request Pairing</button>`);
      const field = id => document.getElementById('meshJoin' + id);
      const submit = field('Submit'), cancel = field('Cancel'), status = field('Status');
      const fields = document.querySelectorAll('#modalBody [data-join-field]'), result = field('Result'), reply = field('Reply');
      let timer, closed = false, mode = 'status', busy = false;
      modalDismissHandler = () => {
        closed = true;
        SwiftBotLifecycle.cancelViewTimer('swiftmesh', timer);
        reply.value = '';
        fields.forEach(wrapper => { const input = wrapper.querySelector('input'); if (input) input.value = ''; });
        status.textContent = '';
      };
      const update = async operation => {
        if (busy || closed) return;
        busy = true;
        SwiftBotLifecycle.cancelViewTimer('swiftmesh', timer);
        document.getElementById('editorError')?.remove();
        submit.disabled = cancel.disabled = true;
        const body = { operation };
        if (operation === 'start') {
          body.request = field('Request').value.trim();
          body.check = field('Check').value.trim();
          body.code = field('Code').value.trim();
        }
        try {
          const data = await postJSON('/api/swiftmesh/backup', body);
          if (closed || !submit.isConnected) return;
          if (operation === 'close' && data.state === 'closed') { hideModal(); return; }
          const waiting = data.state === 'waiting', approved = data.state === 'approved';
          const ended = data.state === 'failed' && operation === 'status';
          fields.forEach(wrapper => { wrapper.hidden = waiting || approved || ended; });
          status.hidden = !waiting && !approved;
          result.hidden = !approved;
          cancel.hidden = !waiting && !approved && !ended;
          cancel.textContent = waiting ? 'Stop Waiting' : 'Clear Request';
          submit.hidden = waiting || ended;
          mode = approved ? 'copy' : 'start';
          submit.textContent = approved ? 'Copy Reply' : 'Request Pairing';
          if (!approved) reply.value = '';
          if (waiting) {
            field('Code').value = '';
            status.textContent = data.verification
              ? 'Approve only the expected Mac in Ruru. Match verification ' + data.verification + '. Closing this window leaves the request pending for up to 10 minutes.'
              : 'Checking the current lease and backup identity…';
          } else if (approved) {
            reply.value = data.reply;
            status.textContent = 'Ruru approved the request. Paste the reply on the backup Mac and enter reply check ' + data.check + '. Clear the request after joining.';
          } else {
            status.textContent = '';
            if (data.state === 'failed') editorFeedback(data.message || 'Pairing failed.');
            else if (operation === 'status' && field('Request').value) editorFeedback('Request ended. Check Ruru before creating a new code.');
          }
          if (waiting || approved) {
            timer = SwiftBotLifecycle.setViewTimeout('swiftmesh', () => update('status'), waiting ? 2000 : 10000);
          }
        } catch (error) {
          if (!closed && submit.isConnected) {
            mode = 'status';
            submit.hidden = false;
            submit.textContent = 'Check Status';
            reply.value = '';
            result.hidden = true;
            status.hidden = true;
            editorFeedback(error.message || 'Could not verify the request. Check your admin session, secure connection and Primary role.');
          }
        } finally {
          busy = false;
          submit.disabled = cancel.disabled = false;
        }
      };
      cancel.addEventListener('click', () => update('close'));
      submit.addEventListener('click', async () => {
        if (mode !== 'copy') return update(mode);
        try {
          await navigator.clipboard.writeText(reply.value);
          submit.textContent = 'Copied';
        } catch {
          reply.select();
          editorFeedback('Copy the selected encrypted reply manually.');
        }
      });
      update('status');
    }

    async function loadSwiftMesh() {
      return readWithNotice('swiftmeshPanels', 'SwiftMesh status', async () => {
        const sent = Date.now();
        const tick = performance.now();
        swiftMeshData = await SwiftBotAPI.getJSON('/api/swiftmesh', { channel: 'swiftmesh' });
        const validity = Number(swiftMeshData.evidenceSeconds);
        swiftMeshData.evidenceUntil = validity > 0 && validity <= 30 ? sent + validity * 1000 : 0;
        swiftMeshData.evidenceTick = swiftMeshData.evidenceUntil ? tick + validity * 1000 : 0;
        return swiftMeshData;
      }, {
        hasData: () => !!swiftMeshData,
        // Don't redraw under an open dialog or while someone is typing.
        rerender: () => {
          if (currentView !== 'swiftmesh' || document.getElementById('modalOverlay')?.classList.contains('active')) return;
          if (!isUserEditingModalOrInput('swiftmeshView')) renderSwiftMeshView();
        }
      });
    }

    function meshCountdown(target) {
      const seconds = Math.max(0, Math.round((new Date(target).getTime() - Date.now()) / 1000));
      const h = Math.floor(seconds / 3600);
      const m = Math.floor((seconds % 3600) / 60);
      const s = seconds % 60;
      return h ? `${h}h ${String(m).padStart(2, '0')}m` : `${m}:${String(s).padStart(2, '0')}`;
    }

    function meshDuration(seconds) {
      const total = Math.max(0, Math.round(Number(seconds) || 0));
      const d = Math.floor(total / 86400);
      const h = Math.floor((total % 86400) / 3600);
      const m = Math.floor((total % 3600) / 60);
      if (d) return `${d}d ${h}h`;
      if (h) return `${h}h ${m}m`;
      return `${m}m`;
    }

    function meshBytes(bytes) {
      const gb = Number(bytes || 0) / 1073741824;
      return gb >= 1 ? `${Math.round(gb)} GB` : '';
    }

    function startSwiftMeshPolling() {
      SwiftBotLifecycle.setViewInterval('swiftmesh', () => {
        if (!swiftMeshData || document.getElementById('modalOverlay')?.classList.contains('active')) return;
        loadSwiftMesh().catch(() => {});
      }, 10000);
      SwiftBotLifecycle.setViewInterval('swiftmesh', () => {
        document.querySelectorAll('[data-standby-expiry]').forEach(el => {
          if (!(Number(el.dataset.standbyExpiry) > Date.now() && Number(el.dataset.standbyTick) > performance.now())) el.textContent = 'Unverified · refresh Ruru evidence';
        });
        document.querySelectorAll('[data-countdown]').forEach(el => { el.textContent = meshCountdown(el.dataset.countdown); });
      }, 1000);
    }

    function meshWitnessBadge(witness, holdingPrimary) {
      if (!witness) return operationalStatusBadge('not_configured', 'Not connected');
      if (holdingPrimary) return operationalStatusBadge('degraded', 'Holding Primary');
      if (witness.health === 'ready') return operationalStatusBadge('healthy', witness.leaseHeld ? 'Lease held' : 'Ready');
      if (witness.health === 'recovering') return operationalStatusBadge('degraded', 'Recovering');
      if (witness.health === 'unreachable') return operationalStatusBadge('failed', 'Unreachable');
      return operationalStatusBadge('unknown', 'Checking');
    }

    function meshNodeStatusBadge(status) {
      const normalized = String(status || '').toLowerCase();
      if (normalized === 'healthy') return operationalStatusBadge('healthy', 'Healthy');
      if (normalized === 'degraded') return operationalStatusBadge('degraded', 'Degraded');
      if (normalized === 'disconnected') return operationalStatusBadge('failed', 'Offline');
      return operationalStatusBadge('unknown', 'Unknown');
    }

    function renderSwiftMeshView() {
      const headerActions = document.getElementById('swiftmeshHeaderActions');
      const top = document.getElementById('swiftmeshTop');
      const panels = document.getElementById('swiftmeshPanels');
      if (!top || !panels) return;
      const mesh = swiftMeshData;
      if (!mesh) {
        if (headerActions) headerActions.innerHTML = '';
        top.innerHTML = '';
        panels.innerHTML = '';
        loadSwiftMesh().catch(() => {});
        return;
      }

      const configured = mesh.configuredMode;
      const isStandalone = configured === 'Standalone';
      const isLeader = configured === 'Leader';
      const isStandby = configured === 'Standby';
      const nodes = mesh.nodes || [];
      const latency = meshAverageLatency(nodes);
      const healthy = nodes.filter(n => n.status === 'healthy').length;
      const runtimeLabel = meshModeLabel(mesh.runtimeMode);
      const configuredLabel = meshModeLabel(configured);
      const transition = mesh.runtimeState && mesh.runtimeState !== 'idle' ? mesh.runtimeState : '';
      const holdingPrimary = Boolean(mesh.holdingPrimaryWhileWitnessUnreachable);
      const h = mesh.handover || {};
      const w = mesh.witness;

      // Sticky header contextual actions
      if (headerActions) {
        if (isStandalone) {
          if (w) {
            headerActions.innerHTML = '';
          } else if (mesh.ruruPairing?.state === 'waiting') {
            headerActions.innerHTML = '<button id="meshHeaderRuruCancel" class="secondary-action" type="button">Cancel Pairing</button>';
          } else {
            headerActions.innerHTML = '<button id="meshHeaderRuruConnect" class="primary-action" type="button"><i class="lucide" data-lucide="shield-check"></i> Connect Ruru…</button>';
          }
        } else {
          let primaryBtn = '';
          if (mesh.ruruManaged) {
            if (mesh.canPairBackup) {
              primaryBtn = '<button id="meshAddBackup" class="primary-action" type="button"><i class="lucide" data-lucide="plus"></i> Add Backup</button>';
            }
          } else if (isLeader) {
            if (h.scheduledAt && !h.isActive) {
              primaryBtn = '<button id="meshHeaderCancelTest" class="secondary-action" type="button">Cancel Test</button>';
            } else if (!h.isActive) {
              primaryBtn = `<button id="meshHeaderRunTest" class="primary-action" type="button" ${h.canRun ? '' : 'disabled title="Needs a Fail Over node connected"'}><i class="lucide" data-lucide="repeat"></i> Run Failover Test</button>`;
            }
          } else if (isStandby && !h.isActive && mesh.runtimeMode !== 'Leader') {
            primaryBtn = '<button id="meshHeaderPromote" class="primary-action" type="button"><i class="lucide" data-lucide="arrow-up-circle"></i> Promote</button>';
          }
          headerActions.innerHTML = `
            <button id="meshRefresh" class="icon-btn" aria-label="Refresh SwiftMesh" data-tooltip="Refresh" type="button"><i class="lucide" data-lucide="refresh-cw"></i></button>
            ${primaryBtn}`;
        }
      }

      // Top KPI summary strip
      const roleState = isStandalone ? 'neutral'
        : !mesh.ruruManaged && ['failed', 'stopped'].includes(mesh.server.state) ? 'critical'
        : (transition || holdingPrimary || w?.health === 'unreachable') ? 'warning' : 'healthy';
      const roleSub = isStandalone ? 'Single-node mode'
        : transition ? transition.charAt(0).toUpperCase() + transition.slice(1) + '…'
        : holdingPrimary ? 'Holding Primary · Ruru unreachable'
        : mesh.ruruManaged ? (w?.leaseHeld ? 'Active · Lease held' : 'Waiting for ownership')
        : configuredLabel !== runtimeLabel ? `Configured as ${configuredLabel}`
        : w?.leaseHeld ? 'Active · Lease held'
        : w ? 'Active' : 'Active · Legacy peer';
      const peerState = !nodes.length ? 'neutral' : healthy < nodes.length ? 'warning' : 'healthy';
      const witnessCellState = !w ? 'neutral'
        : w.health === 'ready' ? 'healthy'
        : w.health === 'recovering' || holdingPrimary ? 'warning'
        : w.health === 'unreachable' ? 'critical' : 'neutral';
      const witnessCellTitle = !w ? 'Ruru · Off'
        : holdingPrimary ? 'Ruru · Holding'
        : `Ruru · ${(MESH_WITNESS_STATUS[w.health] || MESH_WITNESS_STATUS.checking).label}`;
      const witnessCellSub = !w ? 'Not connected'
        : holdingPrimary ? 'Primary kept active per policy'
        : w.leaseHeld && w.health === 'ready' ? `${w.host} · Lease held`
        : w.host;

      const localState = String(mesh.gatewayState || dashboardStatus?.botStatus || '').toLowerCase();
      const awaitingGateway = mesh.ruruManaged && w?.leaseHeld && localState !== 'running';
      top.innerHTML = isStandalone
        ? [
            ubStatusCell('Standalone', 'Single-node mode', 'neutral'),
            ubStatusCell(escapeHTML(witnessCellTitle), escapeHTML(witnessCellSub), witnessCellState)
          ].join('')
        : [
            ubStatusCell(escapeHTML(runtimeLabel), escapeHTML(roleSub), roleState),
            mesh.ruruManaged
              ? ubStatusCell('This Mac', escapeHTML(mesh.gatewayProgress || 'Discord unknown'), awaitingGateway ? 'warning' : 'neutral')
              : ubStatusCell(`${nodes.length} ${nodes.length === 1 ? 'node' : 'nodes'}`, nodes.length ? `${healthy} of ${nodes.length} healthy` : 'None connected', peerState),
            awaitingGateway ? ubStatusCell('Latency —', 'No current Discord session', 'neutral')
              : ubStatusCell(escapeHTML(latency.value === '—' ? 'Latency —' : `Latency ${latency.value}`), escapeHTML(latency.subtitle)),
            ubStatusCell(escapeHTML(witnessCellTitle), escapeHTML(witnessCellSub), witnessCellState)
          ].join('');

      const row = (title, desc, control) => `
        <div class="ub-row">
          <div class="ub-row-text"><div class="ub-row-title">${title}</div>${desc ? `<div class="ub-row-desc">${desc}</div>` : ''}</div>
          ${control}
        </div>`;
      const valueRow = (title, value, desc = '') => row(title, desc, `<span class="ub-row-value">${escapeHTML(value)}</span>`);
      const group = (title, body, action = '', footnote = '') => `
        <section class="ub-group">
          <div class="ub-group-head"><h2>${title}</h2>${action}</div>
          <div class="ub-group-card glass">${body}${footnote ? `<div class="mesh-card-footnote"><i class="lucide" data-lucide="lock"></i><span>${footnote}</span></div>` : ''}</div>
        </section>`;

      // Active notices (only shown when something requires attention right now)
      const notices = [];
      if (holdingPrimary) {
        notices.push(`
          <section class="mesh-notice glass" role="status">
            <span class="mesh-notice-icon"><i class="lucide" data-lucide="shield-alert"></i></span>
            <div class="ub-row-text">
              <div class="ub-row-title">Staying as Primary while Ruru is unreachable</div>
              <div class="ub-row-desc">The local lease deadline has passed, and this Mac is keeping Discord active per your Ruru unreachable policy. Renewal retries continue in the background.</div>
            </div>
          </section>`);
      }
      if (!isStandalone && (h.isActive || h.scheduledAt)) {
        const desc = h.isActive
          ? (isLeader
              ? `The Fail Over has control. It hands back in <strong data-countdown="${escapeHTML(h.endsAt || '')}">${h.endsAt ? meshCountdown(h.endsAt) : '—'}</strong>.`
              : `Handover test in progress: this Mac is acting as Primary${h.endsAt ? ` for <strong data-countdown="${escapeHTML(h.endsAt)}">${meshCountdown(h.endsAt)}</strong> more` : ''}.`)
          : `Failover test starts in <strong data-countdown="${escapeHTML(h.scheduledAt)}">${meshCountdown(h.scheduledAt)}</strong>. The Fail Over takes over for 60 seconds, then hands back automatically.`;
        const control = h.isActive
          ? '<span class="mesh-live-chip">Running</span>'
          : (isLeader ? '<button id="meshCancelTest" class="secondary-action" type="button">Cancel</button>' : '<span class="mesh-live-chip">Scheduled</span>');
        notices.push(`
          <section class="mesh-notice glass" role="status">
            <span class="mesh-notice-icon"><i class="lucide" data-lucide="repeat"></i></span>
            <div class="ub-row-text">
              <div class="ub-row-title">${h.isActive ? 'Failover test in progress' : 'Failover test scheduled'}</div>
              <div class="ub-row-desc">${desc}</div>
            </div>
            ${control}
          </section>`);
      }

      // Section 1: Topology & Nodes (cluster mode)
      const nodeRows = nodes.map(node => {
        const f = node.follower;
        const facts = [
          escapeHTML(node.hostname || ''),
          node.uptimeSeconds ? `up ${meshDuration(node.uptimeSeconds)}` : '',
          escapeHTML([node.cpuName, meshBytes(node.memoryBytes)].filter(Boolean).join(' · ')),
          node.jobsActive ? `${node.jobsActive} ${node.jobsActive === 1 ? 'job' : 'jobs'} running` : ''
        ].filter(Boolean);
        const followerFacts = f ? [
          f.outputAllowed ? (f.gatewayConnected ? 'Connected to Discord' : 'Discord disconnected') : 'Standing by, not sending',
          `${f.activeVoiceMembers} in voice`,
          f.lastEventAt ? `last event ${relativeTime(f.lastEventAt)}` : ''
        ].filter(Boolean) : [];
        const operatorLine = `<span class="ub-item-sub mesh-operator"><i class="lucide" data-lucide="user-cog"></i>${node.operatorID ? `Operator: ${escapeHTML(operatorName(node.operatorID))}` : 'No operator'}</span>`;
        return `
          <div class="ub-item mesh-item${node.status === 'disconnected' ? ' is-off' : ''}">
            <span class="ub-item-icon" style="--brand:${node.status === 'disconnected' ? 'var(--muted)' : meshRoleColor(node.role)};"><i class="lucide" data-lucide="${meshNodeIcon(node)}"></i></span>
            <span class="ub-item-text">
              <span class="ub-item-title mesh-row-meta">
                <span>${escapeHTML(node.displayName || node.hostname || 'Node')}</span>
                ${node.isThisNode ? '<span class="badge">This Mac</span>' : ''}
                <span class="mesh-role-chip">${escapeHTML(meshNodeRoleLabel(node.role))}</span>
                ${meshNodeStatusBadge(node.status)}
              </span>
              ${facts.length ? `<span class="ub-item-sub mesh-facts">${facts.join('<span class="mesh-sep">·</span>')}</span>` : ''}
              ${followerFacts.length ? `<span class="ub-item-sub">${escapeHTML(followerFacts.join(' · '))}</span>` : ''}
              ${operatorLine}
            </span>
            <button class="icon-btn mesh-operator-btn" type="button" data-mesh-icon="${escapeHTML(node.displayName)}" aria-label="Set icon for ${escapeHTML(node.displayName)}" title="Set icon"><i class="lucide" data-lucide="image"></i></button>
            <button class="icon-btn mesh-operator-btn" type="button" data-mesh-operator="${escapeHTML(node.displayName)}" aria-label="Set operator for ${escapeHTML(node.displayName)}" title="Set operator"><i class="lucide" data-lucide="user-cog"></i></button>
            <span class="mesh-node-trailing">${node.status === 'disconnected' && !node.isThisNode && !mesh.ruruManaged
              ? `<button class="icon-btn mesh-operator-btn is-destructive" type="button" data-mesh-forget="${escapeHTML(node.displayName)}" aria-label="Forget ${escapeHTML(node.displayName)}" title="Forget node"><i class="lucide" data-lucide="trash-2"></i></button>`
              : `<span class="mesh-latency">${typeof node.latencyMs === 'number' ? `${Math.round(node.latencyMs)} ms` : '—'}</span>`}</span>
          </div>`;
      }).join('');

      const topologySection = isStandalone ? '' : `
        <section class="ub-group">
          <div class="ub-group-head">
            <h2>${mesh.ruruManaged ? 'Local view' : 'Topology &amp; Nodes'} · ${nodes.length}</h2>
          </div>
          <div class="mesh-topology-stack">
            ${nodes.length ? '<div class="glass mesh-map-card"><div id="meshTopologyMap" class="mesh-map-panel"></div></div>' : ''}
            ${nodes.length
              ? `<div class="ub-list glass">${nodeRows}</div>`
              : `<div class="ub-empty glass"><div class="ub-empty-title">No nodes reported yet</div><div class="ub-empty-sub">${mesh.ruruManaged ? 'Check paired Macs and their readiness in Ruru.' : isLeader ? 'No other nodes have reported to this mesh.' : 'Waiting to reach the Primary at ' + escapeHTML(mesh.leaderAddress || 'its address') + '.'}</div></div>`}
          </div>
        </section>`;

      // Section 2: Ownership & Ruru (always shown)
      const ruruStatusRow = (() => {
        if (!w) {
          const pairing = mesh.ruruPairing;
          if (pairing?.state === 'waiting') {
            return row('Ruru authority',
              'Waiting for approval. In Ruru, open the SwiftBot service and approve this Mac.',
              '<button id="meshRuruCancel" class="secondary-action" type="button">Cancel</button>');
          }
          const desc = pairing?.state === 'failed'
            ? escapeHTML(pairing.message || 'Pairing didn’t finish.') + ' Create a new code in Ruru and try again.'
            : isStandalone
              ? 'Ruru runs on a separate Mac and grants one Mac at a time permission to run the bot. Connect Ruru before adding a backup Mac.'
              : 'Legacy peer deployment without Ruru. Without an independent authority, a network split can leave both Macs running the bot.';
          return row('Ruru authority', desc,
            isStandalone
              ? '<button id="meshRuruConnect" class="secondary-action" type="button">Connect Ruru…</button>'
              : meshWitnessBadge(null, false));
        }
        const desc = w.health === 'unreachable'
          ? (holdingPrimary
              ? `Cannot reach Ruru at ${escapeHTML(w.host)}. Staying as Primary per policy while retrying in the background.`
              : `Cannot reach Ruru at ${escapeHTML(w.host)}. Check the Ruru Mac, its network, and Internet Access. ` + (w.leaseHeld ? 'Current permission lasts until the local lease deadline.' : 'This Mac has no valid local lease and cannot take ownership.'))
          : w.health === 'recovering'
            ? `Ruru at ${escapeHTML(w.host)} is waiting out earlier leases after a restart. New grants and renewals are paused briefly.`
            : `Ruru at ${escapeHTML(w.host)} arbitrates which Mac owns Discord output.`;
        return row('Ruru authority', desc, meshWitnessBadge(w, holdingPrimary));
      })();

      const ownerAndPreferenceRows = (!isStandalone && w) ? (() => {
        const preferred = w.preferredPrimary
          ? (w.preferredIsThisMac && !/\(this mac\)$/i.test(w.preferredPrimary)
              ? `${w.preferredPrimary} (this Mac)`
              : w.preferredPrimary)
          : null;
        const preferredValue = {
          current: preferred || 'None set in Ruru',
          unsupported: 'Not supported by this Ruru',
          unavailable: preferred ? `Unavailable (last: ${preferred})` : 'Unavailable',
          checking: 'Checking…'
        }[w.preferenceStatus] || 'Checking…';
        const preferredDesc = mesh.ruruManaged ? 'Ruru controls priority and automatic return. A preference alone does not establish ownership.' : w.preferenceStatus === 'current' && preferred
          ? 'Configured in Ruru. Reclaims Primary through a coordinated handover once healthy and caught up.'
          : w.preferenceStatus === 'unsupported'
            ? 'This Ruru version is older; the configured Primary reclaims automatically.'
            : 'Choose a preferred Primary in Ruru under Guarding → Preferred Primary.';
        return valueRow('Current owner', w.leaseHeld ? 'This Mac' : w.currentOwner || 'Unverified', 'The Mac holding permission to run the bot. Check Discord separately for connectivity.')
          + valueRow('Preferred Primary', preferredValue, preferredDesc);
      })() : '';

      const unreachablePolicyRow = w && !isStandalone
        ? valueRow('If Ruru becomes unreachable', 'Pause at lease expiry',
            'The Primary can continue until its current lease expires. A standby needs a new grant from Ruru before it can take over.')
        : '';
      const ownershipFootnote = mesh.ruruManaged
        ? (mesh.canPairBackup ? 'Add backups here. Ruru controls priority, automatic failover and return.'
          : 'Adding a backup requires the active Primary, a valid lease and an HTTPS connection to Ruru.')
        : w ? 'Manage this Mac’s Ruru connection in SwiftBot settings.'
          : 'Set up a managed service in SwiftBot settings before adding a backup.';
      const syncRow = mesh.ruruManaged && mesh.syncStatus ? row('Encrypted sync', escapeHTML(mesh.syncStatus), '') : '';

      const hasEvidence = mesh.evidenceUntil > Date.now() && mesh.evidenceTick > performance.now() && Number.isInteger(mesh.readyStandbys)
        && mesh.readyStandbys >= 0 && typeof mesh.automaticFailover === 'boolean';
      const coverage = !hasEvidence ? 'Unverified · check Ruru' : !mesh.automaticFailover
        ? 'Automatic failover off' : mesh.readyStandbys ? `${mesh.readyStandbys} ready` : 'No ready standby';
      const evidenceRows = mesh.ruruManaged ? row('Standbys verified by Ruru',
          `<span data-standby-tick="${Number(mesh.evidenceTick) || 0}" data-standby-expiry="${Number(mesh.evidenceUntil) || 0}">${escapeHTML(coverage)}</span>`, '')
        + row('Local activation', escapeHTML(mesh.activationDiagnostics || 'Unknown'), '')
        + row('Last checkpoint', escapeHTML(mesh.checkpointDiagnostics || 'Unknown'), '')
        + row('Reports to Ruru', escapeHTML(mesh.reportDiagnostics || 'Unknown').split('\n').join('<br>'), '')
        + (mesh.serviceEvents?.length ? row('Recent local events · UTC',
            mesh.serviceEvents.slice(0, 12).map(event => escapeHTML(event)).join('<br>'), '') : '') : '';

      const ownershipSection = group(
        'Ownership & Ruru',
        ruruStatusRow + ownerAndPreferenceRows + evidenceRows + syncRow + unreachablePolicyRow,
        '',
        ownershipFootnote
      );

      // Section 3: Failover & Handback (cluster mode)
      const failoverSection = isStandalone || mesh.ruruManaged ? '' : (() => {
        let primaryActionRow = '';
        if (isLeader) {
          let desc;
          let control;
          if (h.isActive) {
            desc = `Failover currently has control. Auto-reclaims in <strong data-countdown="${escapeHTML(h.endsAt || '')}">${h.endsAt ? meshCountdown(h.endsAt) : '—'}</strong>.`;
            control = '<span class="mesh-live-chip">Running</span>';
          } else if (h.scheduledAt) {
            desc = `Starts in <strong data-countdown="${escapeHTML(h.scheduledAt)}">${meshCountdown(h.scheduledAt)}</strong>. Failover takes over for 60 seconds, then hands back.`;
            control = '<button id="meshCancelTest" class="secondary-action" type="button">Cancel</button>';
          } else {
            desc = h.lastRunAt
              ? `Last run ${escapeHTML(relativeTime(h.lastRunAt))}: <span class="inline-result ${h.lastRunOK ? 'is-ok' : 'is-error'}">${h.lastRunOK ? 'handed over and back' : 'did not complete'}</span>.`
              : 'Hands Primary to the Fail Over for 60 seconds, then takes it back to verify failover end-to-end.';
            if (!h.canRun) desc += ' <span class="mesh-muted">Needs a Fail Over node connected.</span>';
            control = `<button id="meshRunTest" class="secondary-action" type="button" ${h.canRun ? '' : 'disabled'}><i class="lucide" data-lucide="repeat"></i> Run Failover Test</button>`;
          }
          primaryActionRow = row('Failover test', desc, control);
        } else if (isStandby) {
          const acting = mesh.runtimeMode === 'Leader';
          const desc = acting
            ? 'This Mac has taken over as Primary and is currently running the bot.'
            : `Takes over automatically if the Primary goes offline.${mesh.autoReclaimRemainingSeconds > 0 ? ` Hands back in <strong data-countdown="${new Date(Date.now() + mesh.autoReclaimRemainingSeconds * 1000).toISOString()}">${meshCountdown(Date.now() + mesh.autoReclaimRemainingSeconds * 1000)}</strong>.` : ''}`;
          primaryActionRow = row(
            acting ? 'Acting as Primary' : 'Standby failover',
            desc,
            acting || h.isActive ? operationalStatusBadge('healthy', acting ? 'Primary' : 'Test active') : '<button id="meshPromote" class="secondary-action" type="button"><i class="lucide" data-lucide="arrow-up-circle"></i> Promote</button>'
          );
        }

        const handbackValue = mesh.automaticHandbackEnabled
          ? (mesh.autoReclaimAfterHours > 0 ? `Enabled · after ${mesh.autoReclaimAfterHours}h healthy` : 'Enabled · after 60 s healthy')
          : 'Off';
        const handbackRow = valueRow(
          'Automatic handback',
          handbackValue,
          'Returns Discord ownership to the preferred Primary through a coordinated catch-up once it is stable.'
        );
        return group('Failover & Handback', primaryActionRow + handbackRow);
      })();

      // Section 4: Collapsible Technical Diagnostics (cluster mode)
      const diagnosticsSection = isStandalone ? '' : (() => {
        const peerLatencies = nodes.map(n => n.follower?.discordLatencyMs).filter(v => typeof v === 'number');
        const worstPeer = peerLatencies.length ? Math.max(...peerLatencies) : null;
        const local = mesh.localGatewayLatencyMs;
        const driftText = (local != null && worstPeer != null)
          ? `${Math.abs(local - worstPeer)} ms (this Mac ${local} ms · slowest peer ${worstPeer} ms)`
          : '—';
        const lastJob = mesh.lastJobRoute === 'local' && /no remote jobs/i.test(mesh.lastJobSummary || '')
          ? 'None yet'
          : `${mesh.lastJobRoute.charAt(0).toUpperCase() + mesh.lastJobRoute.slice(1)} · ${mesh.lastJobNode}`;
        const cell = (label, value) => `
          <div class="mesh-diag-cell">
            <span class="mesh-diag-label">${escapeHTML(label)}</span>
            <span class="mesh-diag-value">${escapeHTML(value)}</span>
          </div>`;
        return `
          <details id="meshDiagnosticsDetails" class="mesh-diagnostics glass"${swiftMeshDiagnosticsOpen ? ' open' : ''}>
            <summary class="mesh-diagnostics-summary">
              <span class="mesh-diagnostics-summary-left"><i class="lucide" data-lucide="stethoscope"></i><span>Technical diagnostics</span></span>
              <span class="mesh-diagnostics-summary-right">
                <span class="badge">Term ${escapeHTML(String(mesh.leaderTerm ?? 0))}</span>
                <i class="lucide mesh-diagnostics-chevron" data-lucide="chevron-down"></i>
              </span>
            </summary>
            <div class="mesh-diagnostics-body">
              <div class="mesh-diag-grid">
                ${cell('Mesh server', mesh.server.text || '—')}
                ${cell('Connection', mesh.worker.text || '—')}
                ${cell('Leader term', `Term ${mesh.leaderTerm ?? 0}`)}
                ${isLeader ? cell('Registered nodes', String(mesh.registeredWorkers ?? 0)) : ''}
                ${cell('Discord gateway drift', driftText)}
                ${cell('Last job', lastJob)}
              </div>
              <div class="mesh-diag-note">${escapeHTML(mesh.diagnostics || 'No diagnostic messages.')}</div>
            </div>
          </details>`;
      })();

      panels.innerHTML = `${notices.join('')}${topologySection}${ownershipSection}${failoverSection}${diagnosticsSection}`;

      const mapNode = panels.querySelector('#meshTopologyMap');
      if (mapNode && nodes.length) {
        renderSwiftMeshClusterMap(mapNode, nodes, mesh.witness);
      }

      const diagDetails = panels.querySelector('#meshDiagnosticsDetails');
      diagDetails?.addEventListener('toggle', () => {
        swiftMeshDiagnosticsOpen = Boolean(diagDetails.open);
      });

      const act = async (action, extra = {}, inline = false) => {
        try {
          await postJSON('/api/swiftmesh/action', { action, ...extra });
          return true;
        } catch (e) {
          if (inline) throw e;
          const message = requestErrorBody(e)?.error || 'That didn’t work.';
          setMessage(message, 'error');
          return false;
        } finally {
          await loadSwiftMesh().catch(() => {});
          renderSwiftMeshView();
        }
      };

      const confirmThen = async (title, message, confirmLabel, onYes) => {
        if (await confirmDialog({ title, message, confirmLabel })) await onYes();
      };

      const openRuruConnectModal = () => {
        showModal('Connect Ruru', `
          <p class="ub-help">In Ruru, open the SwiftBot service and choose <strong>Pair a Server → Create Code</strong>. Copy the line it shows and paste it here. You’ll approve this Mac in Ruru; no token is copied.</p>
          <label class="mesh-field"><span class="field-label">Pairing code</span><input id="meshRuruCode" class="field-input" placeholder="ruru.example.com 7KQ4-M2XP" autocomplete="off" spellcheck="false"></label>`, `
          <button class="secondary-action" type="button" data-action="hideModal">Cancel</button>
          <button id="meshRuruRequest" class="primary-action" type="button">Request Pairing</button>`);
        const input = document.getElementById('meshRuruCode');
        input.focus();
        document.getElementById('meshRuruRequest').addEventListener('click', event => {
          commitEditor(event.currentTarget,
            () => postJSON('/api/swiftmesh/action', { action: 'ruruPair', pairingCode: input.value }), loadSwiftMesh);
        });
      };

      const runHandoverPrompt = () => confirmThen('Run a failover test?',
        'In about 90 seconds the Fail Over takes over as Primary for 60 seconds, then hands back automatically. Discord replies may pause briefly while roles swap.',
        'Run Test', () => act('handoverTest'));
      const runPromotePrompt = () => confirmThen('Promote this Mac to Primary?',
        'This Mac starts running the bot. The current Primary steps down on its next sync. Discord replies may pause briefly while roles change.',
        'Promote', () => act('promote'));

      panels.querySelector('#meshRunTest')?.addEventListener('click', runHandoverPrompt);
      headerActions?.querySelector('#meshHeaderRunTest')?.addEventListener('click', runHandoverPrompt);
      panels.querySelector('#meshCancelTest')?.addEventListener('click', () => act('cancelHandoverTest'));
      headerActions?.querySelector('#meshHeaderCancelTest')?.addEventListener('click', () => act('cancelHandoverTest'));
      panels.querySelector('#meshPromote')?.addEventListener('click', runPromotePrompt);
      headerActions?.querySelector('#meshHeaderPromote')?.addEventListener('click', runPromotePrompt);
      panels.querySelectorAll('[data-mesh-forget]').forEach(btn => btn.addEventListener('click', () => confirmDestructive(`Forget ${btn.dataset.meshForget}?`,
        'It’s removed from the map until it connects again.', 'Forget', () => act('forget', { node: btn.dataset.meshForget }, true))));
      panels.querySelector('#meshRuruCancel')?.addEventListener('click', () => act('ruruPairCancel'));
      headerActions?.querySelector('#meshHeaderRuruCancel')?.addEventListener('click', () => act('ruruPairCancel'));
      panels.querySelector('#meshRuruConnect')?.addEventListener('click', openRuruConnectModal);
      headerActions?.querySelector('#meshHeaderRuruConnect')?.addEventListener('click', openRuruConnectModal);

      headerActions?.querySelector('#meshAddBackup')?.addEventListener('click', openBackupPairing);

      // Check back quickly while a pairing waits for approval in Ruru.
      SwiftBotLifecycle.cancelViewTimer('swiftmesh', swiftMeshRuruTimer);
      if (mesh.ruruPairing?.state === 'waiting' && SwiftBotLifecycle.getActiveView() === 'swiftmesh') {
        swiftMeshRuruTimer = SwiftBotLifecycle.setViewTimeout('swiftmesh', () => {
          if (!document.getElementById('modalOverlay')?.classList.contains('active')) loadSwiftMesh().catch(() => {});
        }, 2000);
      }

      headerActions?.querySelector('#meshRefresh')?.addEventListener('click', async (e) => {
        e.currentTarget.disabled = true;
        await postJSON('/api/swiftmesh/refresh', {}).catch(() => {});
        await loadSwiftMesh().catch(() => {});
        renderSwiftMeshView();
      });
      panels.querySelectorAll('[data-mesh-icon]').forEach(btn => btn.addEventListener('click', () => {
        const node = nodes.find(n => n.displayName === btn.dataset.meshIcon);
        if (node) openNodeIcon(node, mesh.iconOptions || []);
      }));
      panels.querySelectorAll('[data-mesh-operator]').forEach(btn => btn.addEventListener('click', () => openNodeOperator(btn.dataset.meshOperator, nodes.find(n => n.displayName === btn.dataset.meshOperator)?.operatorID)));
      if (!operatorsData) loadOperators().then(() => { if (currentView === 'swiftmesh') renderSwiftMeshView(); }).catch(() => {});

      refreshIcons();
    }

    // Pick who gets alerts for one SwiftMesh node.
    function openNodeIcon(node, options) {
      showModal(`Icon for ${node.displayName}`, `
        <p class="ub-help">Shown for this node here and in the SwiftBot app. Auto-detect picks one from the Mac’s model.</p>
        <select id="nodeIconSelect" class="field-select" aria-label="Icon">
          <option value="">Auto-detect</option>
          ${options.map(o => `<option value="${escapeHTML(o.symbol)}" ${o.symbol === node.iconOverride ? 'selected' : ''}>${escapeHTML(o.label)}</option>`).join('')}
        </select>`, `
        <span id="nodeIconHint" class="modal-hint"></span>
        <button class="secondary-action" type="button" data-action="hideModal">Cancel</button>
        <button id="nodeIconSave" class="primary-action" type="button">Save</button>`);
      document.getElementById('nodeIconSave').addEventListener('click', async (e) => {
        const button = e.currentTarget;
        button.disabled = true;
        const icon = document.getElementById('nodeIconSelect').value;
        try {
          await postJSON('/api/swiftmesh/action', icon ? { action: 'setIcon', node: node.displayName, icon } : { action: 'setIcon', node: node.displayName });
          await loadSwiftMesh();
          hideModal();
          renderSwiftMeshView();
        } catch (error) {
          button.disabled = false;
          document.getElementById('nodeIconHint').textContent = requestErrorText(error, 'Couldn’t save the icon.');
        }
      });
    }

    function openNodeOperator(nodeName, currentID) {
      const members = (operatorsData?.members || []).slice().sort((a, b) => a.name.localeCompare(b.name));
      showModal(`Operator for ${nodeName}`, `
        <p class="ub-help">They get a Discord DM when something needs a look on ${escapeHTML(nodeName)}: it goes offline, can’t reach Discord, loses its recordings folder, or changes role. Which alerts go out is set in Settings → Operator.</p>
        <select id="nodeOperatorSelect" class="field-select" aria-label="Operator">
          <option value="">Nobody</option>
          ${members.map(m => `<option value="${escapeHTML(m.id)}" ${m.id === currentID ? 'selected' : ''}>${escapeHTML(m.name)}</option>`).join('')}
        </select>`, `
        <button class="secondary-action" type="button" data-action="hideModal">Cancel</button>
        <button id="nodeOperatorSave" class="primary-action" type="button">Save</button>`);
      document.getElementById('nodeOperatorSave').addEventListener('click', event => {
        const userID = document.getElementById('nodeOperatorSelect').value;
        commitEditor(event.currentTarget, () => postJSON('/api/operators', { node: nodeName, userID }),
          () => Promise.all([loadOperators(), loadSwiftMesh()]));
      });
    }


if (typeof SwiftBotLifecycle !== "undefined") {
  SwiftBotLifecycle.registerView("swiftmesh", {
    activate: startSwiftMeshPolling,
    deactivate() {
      if (meshMapObserver) { meshMapObserver.disconnect(); meshMapObserver = null; }
    }
  });
}
