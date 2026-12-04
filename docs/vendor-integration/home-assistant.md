---
title: Home Assistant
sidebar: false
aside: false
---

<script setup>
import { onMounted } from 'vue'
import { useRouter } from 'vitepress'

// This page was split into the Home Assistant section. Old links (README,
// bookmarks, forum posts) land here; send them to the page their anchor is on.
const pages = {
  'installation': 'installation',
  'with-hacs': 'installation#from-the-marketplace',
  'manually': 'installation#manually',
  'adding-the-integration': 'installation#adding-the-integration',
  'connecting-the-headset': 'installation#connecting-the-headset',
  'headset-entities': 'headset-entities',
  'diagnostics': 'diagnostics',
  'rooms-and-areas': 'rooms-and-areas',
  'zones': 'zones',
  'drawing-zones': 'zones#drawing-zones',
  'zone-sensors-and-events': 'zones#zone-sensors-and-events',
  'the-immersive-home-page': 'dashboard',
  'editing-rooms': 'dashboard#editing-rooms',
  'placing-scanners': 'dashboard#placing-scanners',
  'calibrating-the-tracking': 'dashboard#calibrating-the-tracking',
  'heatmap': 'dashboard#heatmap',
  'shared-home': 'shared-home',
  'floor-plan-cards': 'floor-plan-cards',
  '_2d-floor-plan': 'floor-plan-cards#_2d-floor-plan',
  '_3d-dollhouse': 'floor-plan-cards#_3d-dollhouse',
}

const router = useRouter()

onMounted(() => {
  const anchor = decodeURIComponent(window.location.hash.slice(1))
  router.go('/home-assistant/' + (pages[anchor] ?? ''), { replace: true })
})
</script>

# Home Assistant

This page has moved to the [Home Assistant](/home-assistant/) section.
