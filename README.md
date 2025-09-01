# Waterval - Clean Water Access Token System

A smart contract system for pay-per-use water access where users pay only when valves are opened.

## Overview

Waterval implements a token-based water access system where:
- Users purchase tokens for water access
- Water valves are registered with specific costs per minute
- Users pay tokens to open valves for specified durations
- Usage is tracked and logged for transparency

## Core Features

- **Token Management**: Mint and transfer water access tokens
- **Valve Registry**: Register and manage water access points
- **Pay-per-Use**: Open valves by paying tokens for specific durations
- **Usage Tracking**: Monitor water consumption and access history
- **Session Management**: Track active valve sessions with automatic expiry
- **Emergency Controls**: Admin functions for system management

## Smart Contract Functions

### Read-Only Functions

- `get-balance(user)` - Check user's token balance
- `get-valve-info(valve-id)` - Get valve details
- `get-session-info(session-id)` - Get session information
- `get-user-history(user)` - Get user's access history
- `calculate-session-cost(valve-id, duration)` - Calculate cost for valve usage
- `get-contract-stats()` - Get system statistics

### Public Functions

#### Admin Functions (Contract Owner Only)
- `mint-tokens(recipient, amount)` - Create new tokens
- `register-valve(location, cost-per-minute)` - Add new water valve
- `update-valve-cost(valve-id, new-cost)` - Update valve pricing
- `toggle-valve-status(valve-id)` - Enable/disable valve
- `emergency-close-all-valves()` - Emergency shutdown

#### User Functions
- `open-valve(valve-id, duration-minutes)` - Pay to access water valve
- `close-valve(session-id)` - Manually close valve session
- `transfer-tokens(recipient, amount)` - Send tokens to another user
- `claim-expired-session-refund(session-id)` - Get partial refund for expired sessions

## Usage Instructions

### 1. Deploy Contract
Deploy the Waterval.clar contract to Stacks blockchain using Clarinet.

### 2. Register Water Valves
Contract owner registers valves with location and cost:
```clarity
(contract-call? .waterval register-valve "Main Street Pump" u10)
```

### 3. Mint Tokens for Users
Contract owner mints tokens for users:
```clarity
(contract-call? .waterval mint-tokens 'SP1234... u1000)
```

### 4. Open Water Valve
Users pay tokens to access water:
```clarity
(contract-call? .waterval open-valve u1 u30) ;; 30 minutes
```

### 5. Monitor Usage
Check balances and usage history:
```clarity
(contract-call? .waterval get-balance 'SP1234...)
(contract-call? .waterval get-user-history 'SP1234...)
```

## Error Codes

- `u100` - Unauthorized access
- `u101` - Insufficient token balance
- `u102` - Valve not found
- `u103` - Valve already exists
- `u104` - Valve inactive
- `u105` - Invalid amount
- `u106` - Valve already open
- `u107` - Valve not open
- `u108` - Invalid duration

## Development

### Testing
```bash
clarinet test
```

### Console
```bash
clarinet console
```

### Deploy
```bash
clarinet deploy --network testnet
```

## Contract Specifications

- Maximum session duration: 1440 minutes (24 hours)
- Maximum user history: 50 sessions
- Maximum valve access log: 100 entries per valve
- Session expiry: Based on block height (10 blocks ≈ 1 minute)
- Refund policy: 50% refund for expired unused sessions

## Security Features

- Contract owner authorization for admin functions
- Balance validation before valve access
- Session-based access control
- Automatic session expiry
- Emergency shutdown capability

