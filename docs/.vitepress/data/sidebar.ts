import fs from 'fs'
import { camelCase } from 'lodash-es'

export default {
    '/': [
        {
            text: 'Getting Started',
            items: [
                {
                    text: 'Quick Start',
                    link: '/'
                },
                {
                    text: 'Room Setup',
                    link: '/getting-started/room-setup'
                },
                {
                    text: 'Placing Devices',
                    link: '/getting-started/placing-devices'
                },
            ]
        },
        {
            text: 'General',
            items: [
                {
                    text: 'Hand Tracking',
                    link: '/getting-started/hand-tracking'
                },
                {
                    text: 'Map View',
                    link: '/getting-started/map-view'
                },
                {
                    text: 'Locating Phones and Watches',
                    link: '/getting-started/locating-devices'
                },
                {
                    text: 'Voice Assistant',
                    link: '/getting-started/voice-assistant'
                },
                {
                    text: 'Demo Mode',
                    link: '/getting-started/demo-mode'
                }
            ]
        },
        {
            text: 'Smart Home Integration',
            items: [
                {
                    text: 'Home Assistant',
                    link: '/vendor-integration/home-assistant'
                },
            ]
        }
    ],
    '/development/': [
        {
            text: 'Development',
            items: [
                {
                    text: 'Getting Started',
                    link: '/development/'
                },
                {
                    text: 'Testing',
                    link: '/development/testing'
                },
                {
                    text: 'Building',
                    link: '/development/building'
                },
                {
                    text: 'Systems',
                    items: [
                        {
                            text: 'Home API',
                            link: '/development/home-api'
                        },
                        {
                            text: 'Event System',
                            link: '/development/event-system'
                        },
                        {
                            text: 'Interaction System',
                            link: '/development/interaction'
                        },
                        {
                            text: 'Force Feedback',
                            link: '/development/force-feedback'
                        },
                        {
                            text: 'Node Functions',
                            link: '/development/functions'
                        }
                    ]
                }
            ]
        }
    ],
    '/reference/': getReferenceSidebar()

}

function getReferenceSidebar() {
    const files: Record<string, any>[] = []

    for (const file of fs.readdirSync('./reference')) {
        if (!file.endsWith('.md')) continue

        let path_parts = file.split('--').filter(part => part !== 'lib').map(part => capitalize(part))

        if (path_parts[0].startsWith('Event')) {
            path_parts = ['Events', ...path_parts]
        }

        insert_file(files, path_parts, file)
    }

    function insert_file(tree: Record<string, any>[], path_parts: string[], full_path: string) {
        if (path_parts.length === 1) {
            tree.push({
                text: getTitle(path_parts[0]),
                link: `/reference/${full_path}`
            })
            return
        }

        const part = path_parts.shift()!

        let node = tree.find(node => node.text === part)

        if (!node) {
            node = { text: part, items: [] }
            tree.push(node)
        }

        insert_file(node.items, path_parts, full_path)
    }


    return [
        {
            text: 'Reference',
            items: files
        }
    ]
}

function getTitle(name: string): string {
    name = name.split('--').at(-1)!
    name = name.split('.').at(0)!

    return capitalize(camelCase(name))
}

function capitalize(string: string): string {
    return string.charAt(0).toUpperCase() + string.slice(1);
}