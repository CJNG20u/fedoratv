// SPDX-License-Identifier: MIT
function settings(raw) {
    try {
        const value = JSON.parse(raw) || {};
        return {
            order: Array.isArray(value.order) ? value.order : [],
            hidden: Array.isArray(value.hidden) ? value.hidden : []
        };
    } catch (_) {
        return { order: [], hidden: [] };
    }
}

function ordered(rows, order) {
    const byId = new Map(rows.map(row => [row.id, row]));
    const result = [];
    for (const id of order.concat(rows.map(row => row.id))) {
        if (byId.has(id)) {
            result.push(byId.get(id));
            byId.delete(id);
        }
    }
    return result;
}
